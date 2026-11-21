#!/bin/bash
# Does the SoC reach its deep sleep states (aosd / cxsd / ddr in qcom_stats) once the pending
# sync_state() calls are forced? Two stages, one suspend after each:
#   1. interconnects: every node is held at INT_MAX (the boot floor) because 1dfa000.crypto,
#      a consumer of two NoCs, has no driver in Fedora's kernel (CONFIG_CRYPTO_DEV_QCE unset)
#   2. GCC + GPU clock controller: power domains that were on at boot are kept on because
#      3d6a000.gmu never binds a driver (msm drives it directly)
# Forcing sync_state can't be undone at runtime. A reboot puts everything back.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); LOG=$HERE/sync-state-test.log
[ $EUID -eq 0 ] || { echo "run with sudo"; exit 1; }
grep -qa 'asus,zenbook-a14-ux3407qa' /proc/device-tree/compatible || { echo "not the Zenbook A14"; exit 1; }
exec > >(tee "$LOG") 2>&1

DBG=/sys/kernel/debug
ICC="platform/soc@0/1700000.interconnect platform/interconnect-1"
CC="platform/soc@0/100000.clock-controller platform/soc@0/3d90000.clock-controller"
BAT=/sys/class/power_supply/qcom-battmgr-bat

echo "== $(date)  kernel $(uname -r)  BIOS $(cat /sys/class/dmi/id/bios_version)"

pending() {
	echo "== providers waiting for sync_state() (and the consumer links holding them)"
	local f d n l
	for f in $(find /sys/devices -name state_synced 2>/dev/null); do
		[ "$(cat "$f")" = 0 ] || continue
		d=$(dirname "$f"); n=$(basename "$d")
		echo "   ${d#/sys/devices/}"
		for l in /sys/class/devlink/*:"$n"--*; do
			[ -e "$l" ] && [ "$(cat "$l/status")" != active ] && echo "      $(cat "$l/status"): ${l##*--}"
		done
	done
}

icc() {
	local f=$DBG/interconnect/interconnect_summary
	[ -r "$f" ] || { echo "== $1: no $f"; return; }
	echo "== $1: interconnect nodes at INT_MAX (boot floor):" \
		"$(awk '/^[^ -]/ && NF >= 3 && ($(NF-1) == 2147483647 || $NF == 2147483647)' "$f" | wc -l)" \
		"of $(awk '/^[^ -]/ && NF >= 3' "$f" | wc -l)"
	echo "   nodes with a vote (avg / peak kBps):"
	awk '/^[^ -]/ && NF >= 3 && ($(NF-1) + 0 > 0 || $NF + 0 > 0) {
		printf "     %-42s %12s %12s\n", $1, $(NF-1), $NF }' "$f" | head -80
}

genpd() {
	local f=$DBG/pm_genpd/pm_genpd_summary
	[ -r "$f" ] || { echo "== $1: no $f"; return; }
	echo "== $1: power domains that are on (name, status, perf state)"
	awk '/^[A-Za-z0-9_]/ && $2 ~ /^on/ { printf "     %-34s %-6s %s\n", $1, $2, $NF }' "$f"
}

clks() {
	local f=$DBG/clk/clk_summary
	[ -r "$f" ] || { echo "== $1: no $f"; return; }
	echo "== $1: enabled clocks: $(awk 'NR > 3 && $2 ~ /^[0-9]+$/ && $2 > 0' "$f" | wc -l)"
	awk 'NR > 3 && $2 ~ /^[0-9]+$/ && $2 > 0 { printf "     %s(%s)", $1, $2; if (++n % 4 == 0) print "" }
		END { print "" }' "$f"
}

socstats() {
	echo "== $1: qcom_stats"
	local f
	for f in "$DBG"/qcom_stats/*; do
		printf '   %-10s %s\n' "$(basename "$f")" "$(tr -s ' \n' ' ' < "$f")"
	done
}

power() {
	# 20 s awake at idle: average battery draw (only meaningful when discharging) and SoC temperature
	local st w t
	st=$(cat $BAT/status)
	w=$(for i in $(seq 20); do cat $BAT/power_now; sleep 1; done | awk '{s += $1} END {printf "%.2f", s / NR / 1e6}')
	t=$(cat /sys/class/thermal/thermal_zone*/type | paste - <(cat /sys/class/thermal/thermal_zone*/temp) |
		awk '$1 ~ /^(cpu|gpuss)/ && $2 > m {m = $2} END {print int(m / 1000)}')
	echo "== $1: battery $st, $w W average over 20 s idle, hottest CPU/GPU zone $t degC"
}

suspend_cycle() {
	local ok fail t0 i
	ok=$(cat /sys/power/suspend_stats/success); fail=$(cat /sys/power/suspend_stats/fail)
	t0=$(date +%s)
	echo
	echo "################################################################################"
	echo "## $1: suspending in 10 s. Leave it asleep for AT LEAST 2 MINUTES, then wake it"
	echo "## with a key press. This script carries on by itself after the wake."
	echo "################################################################################"
	sleep 10
	sync
	systemctl suspend
	for i in $(seq 3600); do
		[ "$(cat /sys/power/suspend_stats/success)" != "$ok" ] && break
		[ "$(cat /sys/power/suspend_stats/fail)" != "$fail" ] && { echo "!! suspend FAILED: $(cat /sys/power/suspend_stats/last_failed_dev)"; break; }
		sleep 1
	done
	sleep 8                         # the EC hook writes its sleep report a few seconds after wake
	echo "== $1: woke up. Sleep report:"
	journalctl -q -o cat -t zenbook-a14-ec --since "@$t0" | grep -E 'slept|SoC|fan at wake' | sed 's/^/   /'
	echo "== $1: kernel errors/warnings since the suspend:"
	journalctl -q -k -o cat -p warning --since "@$t0" --until "@$(date +%s)" | sed 's/^/   /' | head -30
}

force() {
	local d
	for d in "$@"; do
		if [ "$(cat "/sys/devices/$d/state_synced")" = 1 ]; then
			echo "   $d: already synced"
		elif printf 1 > "/sys/devices/$d/state_synced"; then
			echo "   $d: sync_state() forced -> state_synced=$(cat "/sys/devices/$d/state_synced")"
		else
			echo "   $d: FAILED to force sync_state()"
		fi
	done
}

# ---- baseline -------------------------------------------------------------------------------
pending
socstats baseline
icc baseline
genpd baseline
clks baseline
power baseline

# ---- stage 1: interconnects -----------------------------------------------------------------
echo
echo "== STAGE 1: forcing sync_state() on the two interconnect providers held by 1dfa000.crypto"
force $ICC
sleep 2
journalctl -q -k -o cat -p warning --since "@$(( $(date +%s) - 10 ))" --until "@$(date +%s)" | sed 's/^/   kernel: /'
icc "after stage 1"
power "after stage 1"
suspend_cycle "STAGE 1"
socstats "after stage 1 suspend"

# ---- stage 2: GCC + GPU CC power domains ----------------------------------------------------
echo
echo "== STAGE 2: forcing sync_state() on GCC and the GPU clock controller (held by 3d6a000.gmu)"
force $CC
sleep 2
journalctl -q -k -o cat -p warning --since "@$(( $(date +%s) - 10 ))" --until "@$(date +%s)" | sed 's/^/   kernel: /'
genpd "after stage 2"
clks "after stage 2"
power "after stage 2"
suspend_cycle "STAGE 2"
socstats "after stage 2 suspend"

echo
pending
echo "== done. Everything forced here lasts until the next reboot. Log: $LOG"
