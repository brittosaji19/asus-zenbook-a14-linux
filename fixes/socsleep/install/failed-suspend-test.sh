#!/bin/bash
# 2026-11-24/25: the laptop stayed awake with the lid closed for hours (warm, fan on). Every
# suspend failed: "xhci-hcd xhci-hcd.N.auto: PM: failed to suspend async: error -22", 2277 times
# on 11-24 (PowerDevil retries every ~11 s). That xHCI had died earlier ("HC died; cleaning up"),
# each time ~2-6 s after the external monitor's built-in USB hub (USB-C with USB passthrough;
# GenesysLogic 05e3:0625 SuperSpeed + 05e3:0610) came up at SuperSpeed on a USB-C port. When
# it came up USB2 only (4-lane DP), it ran for 45 min without trouble. And after the first failed suspend the two sleep hook units stayed active until
# shutdown, so the post hooks never ran: the EC kept the 38 degC sleep value while the laptop was
# in use, keyboard backlight off, lid wakeup off.
#   1  forced failed suspend (systemd-suspend.service ExecStartPre=/bin/false, in /run): both hook
#      units must stop again, post hooks run, temp daemon pushing again
#   2  re-bind a healthy USB-C xHCI (nothing plugged in): comes back, port still works
#   3  real suspend after that re-bind (wake with a key)
#   4  optional, needs the monitor: let the xHCI die, unplug, suspend: the pre hook re-binds it and
#      the suspend works
#   5  optional, needs the monitor: root cause. The xHCI dies when the PHY drops USB3 for 4-lane
#      DP (qmp_combo_typec_mux_set -> DP_ONLY) under a live SuperSpeed link. Monitor in USB 3
#      mode (2-lane DP + USB3) vs USB 2.0 mode, with the PHY's mode switches logged.
# Stages 4-5 only mean something when the hub comes up at SuperSpeed; a USB2-only plug-in is
# reported as inconclusive (replug it, e.g. flipped).
# Nothing persists: the drop-in is in /run, the PHY debug messages are turned off at the end.
# Usage: failed-suspend-test.sh [STAGE...]   (default: all; e.g. "4 5" for the monitor tests)
set -u
STAGES=" ${*:-1 2 3 4 5} "
want() { [[ "$STAGES" == *" $1 "* ]]; }
HERE=$(cd "$(dirname "$0")" && pwd); LOG=$HERE/failed-suspend-test.log
[ $EUID -eq 0 ] || { echo "run with sudo"; exit 1; }
grep -qa 'asus,zenbook-a14-ux3407qa' /proc/device-tree/compatible || { echo "not the Zenbook A14"; exit 1; }
exec > >(tee "$LOG") 2>&1

TREE=$(cd "$HERE/../../.." && pwd)
DROPIN=/run/systemd/system/systemd-suspend.service.d/zz-zenbook-a14-fail-test.conf
UNITS="zenbook-a14-ec-sleep.service zenbook-a14-socsleep-sleep.service"
DYN=/sys/kernel/debug/dynamic_debug/control
SOCSLEEP=/usr/local/sbin/zenbook-a14-socsleep

cleanup() {
	if [ -e "$DROPIN" ]; then rm -f "$DROPIN"; systemctl daemon-reload; fi
	echo 'file phy-qcom-qmp-combo.c -p' > "$DYN" 2>/dev/null
}
trap cleanup EXIT

ask() {   # $1 = prompt; returns 1 if the answer is s (skip)
	local a; read -r -p "$1 [Enter = go, s = skip] " a </dev/tty; [ "$a" != s ]
}
units_state() { for u in $UNITS; do printf '%s=%s ' "${u%.service}" "$(systemctl is-active "$u")"; done; echo; }
usb_tree() { lsusb -t 2>/dev/null | sed 's/^/   /'; }
# Journal positions are cursors, not --since: the first kernel lines of a boot carry future
# timestamps (RTC read as UTC, +5:30 until the clock is set), and --since only seeks, so for -k
# it lands at the start of the boot and old lines come back (2026-11-25: "DIED after 0 s").
mark() { journalctl -q -n 1 -o export | sed -n 's/^__CURSOR=//p'; }
died_since() { journalctl -q -k -o cat --after-cursor "$1" -g 'HC died' | wc -l; }
ss_since() {   # did anything come up at SuperSpeed after cursor $1?
	journalctl -q -k -o cat --after-cursor "$1" -g 'new SuperSpeed' | grep -q . &&
		echo "it came up at SuperSpeed" || echo "it came up USB2 only: INCONCLUSIVE, replug (flipped) and retry"
}

# Type-C port0 = a600000.usb (PHY fd5000), port1 = a800000.usb (PHY fda000)
TYPEC_CTRL=(a600000.usb a800000.usb)
dead_ports() {   # USB-C controllers whose xHCI has no driver: nothing can enumerate there
	local c x
	for c in "${TYPEC_CTRL[@]}"; do
		x=$(basename /sys/devices/platform/soc@0/$c/xhci-hcd.*.auto)
		[ -e "/sys/devices/platform/soc@0/$c/$x/driver" ] || echo "$c"
	done
}
ensure_ports() {   # a wedged controller only comes back after a suspend (dwc3 core reset)
	local d
	d=$(dead_ports | tr '\n' ' ')
	[ -z "$d" ] && return 0
	echo "   !! no USB right now on: $d(xHCI unbound after a death)"
	if ask "   suspend once now so it is reset and the post hook binds it again?"; then
		real_suspend "reset"
		$SOCSLEEP status | grep xHCI
	fi
}
monitor_port() {   # which Type-C port has a partner, and is its xHCI usable
	local i c out=""
	for i in 0 1; do
		[ -e "/sys/class/typec/port$i-partner" ] || continue
		c=${TYPEC_CTRL[$i]}
		out+="monitor on Type-C port$i ($c)$(dead_ports | grep -qx "$c" && echo ': NO xHCI, trial invalid') "
	done
	echo "${out:-no Type-C partner seen}"
}

real_suspend() {   # $1 = label
	local ok fail t0 c0 i
	ok=$(cat /sys/power/suspend_stats/success); fail=$(cat /sys/power/suspend_stats/fail); t0=$(date +%s); c0=$(mark)
	echo "== $1: suspending now. Leave it >= 20 s, then wake it with a key."
	systemctl suspend
	for i in $(seq 60); do
		[ "$(cat /sys/power/suspend_stats/success)" != "$ok" ] && break
		[ "$(cat /sys/power/suspend_stats/fail)" != "$fail" ] && break
		sleep 1
	done
	sleep 6
	if [ "$(cat /sys/power/suspend_stats/fail)" != "$fail" ]; then
		echo "!! $1: suspend FAILED ($(cat /sys/power/suspend_stats/last_failed_dev) $(cat /sys/power/suspend_stats/last_failed_errno))"
	elif [ "$(cat /sys/power/suspend_stats/success)" != "$ok" ]; then
		echo "== $1: suspend OK, back after $(( $(date +%s) - t0 )) s wall clock"
	else
		echo "!! $1: no suspend within 60 s"
	fi
	journalctl -q -o cat -t zenbook-a14-ec -t zenbook-a14-socsleep --after-cursor "$c0" |
		grep -E 'slept|SoC|fan at wake|xhci|xHCI|re-bound|lid' | sed 's/^/   /'
	journalctl -q -k -o cat --after-cursor "$c0" -g 'failed to suspend|HC died|probe with driver' | sed 's/^/   kernel: /' | head -5
	echo "   units after: $(units_state)"
}

echo "== $(date)  kernel $(uname -r)"
for f in fixes/ec/zenbook-a14-ec:/usr/local/sbin/zenbook-a14-ec fixes/socsleep/zenbook-a14-socsleep:$SOCSLEEP \
	fixes/ec/install/zenbook-a14-ec-sleep.service:/etc/systemd/system/zenbook-a14-ec-sleep.service \
	fixes/socsleep/install/zenbook-a14-socsleep-sleep.service:/etc/systemd/system/zenbook-a14-socsleep-sleep.service; do
	cmp -s "$TREE/${f%%:*}" "${f#*:}" || { echo "!! ${f#*:} is not the tree's copy: sudo $TREE/zenbook-a14 enable ec socsleep"; exit 1; }
done
echo "== sleep.target wants: $(systemctl show -p Wants --value sleep.target)"
echo "== suspend.target wants: $(systemctl show -p Wants --value suspend.target) (should not list the hook units)"
echo "== units: $(units_state)"
$SOCSLEEP status
echo

# ---------------------------------------------------------------------------------------
echo "== STAGE 1: forced failed suspend. The screen may lock; nothing sleeps."
if want 1 && ask "stage 1?"; then
	mkdir -p "${DROPIN%/*}"
	printf '[Service]\nExecStartPre=/bin/false\n' > "$DROPIN"
	systemctl daemon-reload
	c0=$(mark)
	systemctl suspend
	for i in $(seq 60); do
		journalctl -q -o cat -t systemd-logind --after-cursor "$c0" -g "Operation 'suspend' finished" | grep -q . && break
		sleep 1
	done
	sleep 3
	rm -f "$DROPIN"; systemctl daemon-reload
	journalctl -q -o cat --after-cursor "$c0" -g 'Dependency failed for suspend.target' | sed 's/^/   systemd: /'
	echo "   units after: $(units_state)"
	journalctl -q -o cat -t zenbook-a14-ec -t zenbook-a14-socsleep --after-cursor "$c0" | sed 's/^/   /'
	pass=yes
	for u in $UNITS; do [ "$(systemctl is-active "$u")" = inactive ] || pass=no; done
	journalctl -q -o cat -t zenbook-a14-ec --after-cursor "$c0" -g 'fan at wake' | grep -q . || pass=no
	[ -e /run/zenbook-a14-ec/sleeping ] && pass=no
	[ "$(cat /sys/devices/platform/gpio-keys/power/wakeup)" = enabled ] || pass=no
	echo "== STAGE 1: $([ $pass = yes ] && echo "PASS: both units stopped, post hooks ran" || echo "!! FAIL")"
fi
echo

# ---------------------------------------------------------------------------------------
echo "== STAGE 2: re-bind a USB-C xHCI with nothing on it"
usb_tree
if want 2 && ask "stage 2? (unplug everything from the USB-C port you want to test first)"; then
	for c in a800000.usb a600000.usb; do
		x=$(basename /sys/devices/platform/soc@0/$c/xhci-hcd.*.auto)
		if ls -d /sys/devices/platform/soc@0/$c/$x/usb*/[0-9]*-[1-9]* >/dev/null 2>&1; then
			echo "   $c ($x) has a device on it, skipping"; continue
		fi
		before="control=$(cat /sys/devices/platform/soc@0/$c/power/control) wakeup=$(cat /sys/devices/platform/soc@0/$c/power/wakeup)"
		c2=$(mark)
		$SOCSLEEP usb-recover "$c"; rc=$?
		after="control=$(cat /sys/devices/platform/soc@0/$c/power/control) wakeup=$(cat /sys/devices/platform/soc@0/$c/power/wakeup)"
		echo "   rc=$rc  before: $before  after: $after"
		journalctl -q -k -o cat --after-cursor "$c2" -g "$x" | sed 's/^/   kernel: /' | tail -6
		break
	done
	usb_tree
	ask "   plug a USB device (stick, mouse, the monitor) into that port: does it show up?" && { sleep 3; usb_tree; }
	want 3 && ask "stage 3: real suspend after the re-bind?" && real_suspend "STAGE 3"
fi
echo

# ---------------------------------------------------------------------------------------
echo "== STAGE 4: the real case, needs the monitor (USB-C with USB passthrough)"
if want 4 && ask "stage 4? unplug the monitor first, plug it into a USB-C port when asked"; then
	ensure_ports
	c0=$(mark)
	echo "   plug the monitor in now. Waiting up to 90 s for an xHCI to die..."
	for i in $(seq 90); do [ "$(died_since "$c0")" -gt 0 ] && break; sleep 1; done
	journalctl -q -k -o cat --after-cursor "$c0" -g 'xhci|SuperSpeed|USB disconnect|U1|U2' | sed 's/^/   kernel: /' | head -20
	if [ "$(died_since "$c0")" -gt 0 ]; then
		echo "   it died. Unplug the monitor."
		ask "   unplugged?"
		$SOCSLEEP status
		real_suspend "STAGE 4"
		echo "   after wake (the post hook should have bound it again):"
		$SOCSLEEP status | grep xHCI
		ask "   plug the monitor back in: does its USB (keyboard, receiver) work again?" && { sleep 5; usb_tree; }
	else
		echo "   no xHCI died in 90 s; $(ss_since "$c0")"
		usb_tree
	fi
fi
echo

# ---------------------------------------------------------------------------------------
try_monitor() {   # $1 = label
	local t0 c0 i
	ensure_ports
	t0=$(date +%s); c0=$(mark)
	echo "   $1: plug the monitor in now; watching 60 s"
	for i in $(seq 60); do [ "$(died_since "$c0")" -gt 0 ] && break; sleep 1; done
	echo "   $1: $(monitor_port)"
	if [ "$(died_since "$c0")" -gt 0 ]; then
		echo "   $1: xHCI DIED after $(( $(date +%s) - t0 )) s; $(ss_since "$c0")"
	else
		echo "   $1: xHCI SURVIVED 60 s; $(ss_since "$c0")"
		usb_tree
	fi
	# PHY modes: 0 = USB3+DP (2-lane DP), 1 = DP only (4-lane, USB3 PHY powered off), 2 = USB3 only
	journalctl -q -k -o short-monotonic --after-cursor "$c0" \
		-g 'typec_mux_set|new SuperSpeed|USB disconnect|not responding|HC died' |
		sed -E 's/^\[ *([0-9.]+)\] [^ ]+ kernel: /   [\1] /; s/(mode|to) 0( |$)/\1 0=USB3+DP\2/g; s/(mode|to) 1( |$)/\1 1=DP-only\2/g; s/(mode|to) 2( |$)/\1 2=USB3-only\2/g' |
		grep -vE 'usb [0-9]+-[0-9]+\.[0-9]+: USB disconnect' | head -14
	ask "   unplug the monitor, then continue"
	if [ "$(died_since "$c0")" -gt 0 ]; then
		echo "   the controller is wedged until a suspend resets it:"
		real_suspend "$1 recovery"
		$SOCSLEEP status | grep xHCI
	fi
}
echo "== STAGE 5: which USB-C mode the monitor ends in, and whether the xHCI survives it"
echo "   (with the monitor in USB 2.0 mode the PHY should switch to DP only right before it dies)"
if want 5 && ask "stage 5? unplug the monitor first"; then
	ensure_ports
	echo 'file phy-qcom-qmp-combo.c +p' > "$DYN"
	echo "   5a: set the monitor's USB-C option to USB 3 / high data speed (2-lane DP + USB3)"
	ask "   set?" && try_monitor "5a monitor in USB 3 mode"
	echo "   5b: now set it back to USB 2.0 (4-lane DP + USB2)"
	ask "   set?" && try_monitor "5b monitor in USB 2.0 mode"
	echo 'file phy-qcom-qmp-combo.c -p' > "$DYN"
fi
echo
echo "== done. Log: $LOG"
$SOCSLEEP status
