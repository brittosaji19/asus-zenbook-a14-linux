#!/bin/bash
# Follow-up to deep-sleep-test.sh (2026-11-21): with a400000.usb wakeup off, the next wake came
# from the lid IRQ (130, gpio92) < 1 ms after aosd. Both spurious wakes were rising-edge wake
# IRQs whose line was already high (lid open; USB DP), and both only fire once the SoC reaches
# aosd/cxsd. The working idea: the PDC reports an edge for an armed input that is already high
# when it takes over in AOSS sleep.
#   A: lid open, gpio-keys (lid only) wakeup OFF -> stays asleep? does a key press wake it?
#   B: gpio-keys wakeup ON, close the lid (line low) -> stays asleep? does opening wake it?
# Nothing persists: a reboot undoes all of it.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); LOG=$HERE/lid-wake-test.log
[ $EUID -eq 0 ] || { echo "run with sudo"; exit 1; }
grep -qa 'asus,zenbook-a14-ux3407qa' /proc/device-tree/compatible || { echo "not the Zenbook A14"; exit 1; }
exec > >(tee "$LOG") 2>&1

PROVIDERS="platform/soc@0/1700000.interconnect platform/interconnect-1
	platform/soc@0/100000.clock-controller platform/soc@0/3d90000.clock-controller"
MP=/sys/devices/platform/soc@0/a400000.usb
KEYS=/sys/devices/platform/gpio-keys
BAT=/sys/class/power_supply/qcom-battmgr-bat
EV=/dev/input/$(basename "$(ls -d $KEYS/input/input*/event* | head -1)")

lid() {   # EVIOCGSW: bit 0 = SW_LID
	python3 -I -c 'import array, fcntl, sys
b = array.array("B", [0] * 8)
with open(sys.argv[1], "rb") as f:
    fcntl.ioctl(f, (2 << 30) | (len(b) << 16) | (ord("E") << 8) | 0x1b, b)
print("closed" if b[0] & 1 else "open")' "$EV"
}
irqcount() { awk -v i="$1:" '$1 == i {s = 0; for (c = 2; c <= 9; c++) s += $c; print s}' /proc/interrupts; }
irqof() { awk -v n="$1" '$NF == n {sub(":", "", $1); print $1}' /proc/interrupts; }

wait_for_sleep() {    # $1 = label, $2 = awake seconds to wait for the suspend to start
	local ok fail t0 i lid0 usb0 w
	ok=$(cat /sys/power/suspend_stats/success); fail=$(cat /sys/power/suspend_stats/fail)
	t0=$(date +%s); lid0=$(irqcount "$LIDIRQ"); usb0=$(irqcount "$USBIRQ")
	for i in $(seq "$2"); do
		[ "$(cat /sys/power/suspend_stats/success)" != "$ok" ] && break
		[ "$(cat /sys/power/suspend_stats/fail)" != "$fail" ] && { echo "!! suspend FAILED: $(cat /sys/power/suspend_stats/last_failed_dev)"; break; }
		sleep 1
	done
	if [ "$(cat /sys/power/suspend_stats/success)" = "$ok" ]; then
		echo "!! $1: no suspend happened within $2 s"
		return
	fi
	sleep 8
	echo "== $1: back after $(( $(date +%s) - t0 )) s wall clock, lid now $(lid)"
	journalctl -q -o cat -t zenbook-a14-ec --since "@$t0" | grep -E 'slept|SoC' | sed 's/^/   /'
	w=$(cat /sys/power/pm_wakeup_irq 2>/dev/null)
	echo "   last wakeup IRQ: ${w:-?} $(grep -E "^ *${w:-x}:" /proc/interrupts | awk '{print $(NF-3), $(NF-2), $(NF-1), $NF}')"
	echo "   lid IRQ fired $(( $(irqcount "$LIDIRQ") - lid0 ))x, dp_hs_phy_1 $(( $(irqcount "$USBIRQ") - usb0 ))x"
	journalctl -q -o cat -t systemd-logind --since "@$t0" | grep -iE 'lid|suspend' | sed 's/^/   logind: /'
	journalctl -q -k -o cat -p warning --since "@$t0" --until "@$(date +%s)" | sed 's/^/   kernel: /' | head -20
}

LIDIRQ=$(irqof lid); USBIRQ=$(irqof dp_hs_phy_1)
echo "== $(date)  kernel $(uname -r)  battery $(cat $BAT/status) $(( $(cat $BAT/energy_now) * 100 / $(cat $BAT/energy_full) ))%"
echo "== lid input $EV: $(lid), lid IRQ $LIDIRQ, dp_hs_phy_1 IRQ $USBIRQ"
for d in $PROVIDERS; do
	[ "$(cat "/sys/devices/$d/state_synced")" = 1 ] || { printf 1 > "/sys/devices/$d/state_synced" && echo "   forced sync_state: $d"; }
done
echo disabled > $MP/power/wakeup
echo "== all four providers synced, a400000.usb wakeup $(cat $MP/power/wakeup)"
[ "$(lid)" = open ] || { echo "open the lid and run this again"; exit 1; }

echo
echo "== A: lid open, lid wakeup OFF"
echo disabled > $KEYS/power/wakeup
echo "################################################################################"
echo "## A: suspending in 10 s. Leave it asleep for AT LEAST 3 MINUTES with the lid"
echo "## OPEN, then wake it with a KEY PRESS (not the lid, not the power button)."
echo "################################################################################"
sleep 10; sync
systemctl suspend
wait_for_sleep A 60

echo
echo "== B: lid wakeup back ON"
echo enabled > $KEYS/power/wakeup
echo "################################################################################"
echo "## B: CLOSE THE LID now. Keep it closed for AT LEAST 3 MINUTES, then open it."
echo "## Don't press any key. The script waits up to 2 minutes for the lid suspend."
echo "################################################################################"
wait_for_sleep B 120

echo
echo "== done. gpio-keys wakeup: $(cat $KEYS/power/wakeup), a400000.usb wakeup: $(cat $MP/power/wakeup) (until reboot)"
echo "   Log: $LOG"
