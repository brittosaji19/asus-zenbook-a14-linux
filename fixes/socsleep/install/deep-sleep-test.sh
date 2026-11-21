#!/bin/bash
# Follow-up to sync-state-test.sh (2026-11-21): with all four providers synced, the SoC reaches
# cxsd/aosd but wakes in < 1 s every time. Wake IRQ: PDC 52 "dp_hs_phy_1", the USB2 line
# interrupt of the multiport controller a400000.usb (nothing plugged in; dwc3-qcom arms DP for a
# rising edge = "device connected"). This test turns wakeup off for that controller only, then
# suspends once.
# Works on a fresh boot too: it forces the pending sync_state() calls first. Nothing persists;
# a reboot undoes all of it.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); LOG=$HERE/deep-sleep-test.log
[ $EUID -eq 0 ] || { echo "run with sudo"; exit 1; }
grep -qa 'asus,zenbook-a14-ux3407qa' /proc/device-tree/compatible || { echo "not the Zenbook A14"; exit 1; }
exec > >(tee "$LOG") 2>&1

PROVIDERS="platform/soc@0/1700000.interconnect platform/interconnect-1
	platform/soc@0/100000.clock-controller platform/soc@0/3d90000.clock-controller"
MP=/sys/devices/platform/soc@0/a400000.usb
BAT=/sys/class/power_supply/qcom-battmgr-bat
IRQ=$(awk '/dp_hs_phy_1$/ {sub(":", "", $1); print $1}' /proc/interrupts)

echo "== $(date)  kernel $(uname -r)  battery $(cat $BAT/status) $(( $(cat $BAT/energy_now) * 100 / $(cat $BAT/energy_full) ))%"
echo "== sync_state"
for d in $PROVIDERS; do
	if [ "$(cat "/sys/devices/$d/state_synced")" = 1 ]; then
		echo "   $d: synced"
	elif printf 1 > "/sys/devices/$d/state_synced"; then
		echo "   $d: forced now"
	else
		echo "   $d: FAILED"
	fi
done
echo "== USB wakeup: a400000.usb (multiport) $(cat $MP/power/wakeup) -> disabled; USB-C controllers left as they are"
echo disabled > $MP/power/wakeup
for d in a600000 a800000; do echo "   $d.usb: $(cat /sys/devices/platform/soc@0/$d.usb/power/wakeup)"; done
irq0=$(awk -v i="$IRQ:" '$1 == i {s = 0; for (c = 2; c <= 9; c++) s += $c; print s}' /proc/interrupts)

ok=$(cat /sys/power/suspend_stats/success); fail=$(cat /sys/power/suspend_stats/fail)
t0=$(date +%s)
echo
echo "################################################################################"
echo "## suspending in 10 s. Leave it asleep for AT LEAST 3 MINUTES (on battery),"
echo "## then wake it with a key press. The script carries on by itself."
echo "################################################################################"
sleep 10
sync
systemctl suspend
for i in $(seq 3600); do
	[ "$(cat /sys/power/suspend_stats/success)" != "$ok" ] && break
	[ "$(cat /sys/power/suspend_stats/fail)" != "$fail" ] && { echo "!! suspend FAILED: $(cat /sys/power/suspend_stats/last_failed_dev)"; break; }
	sleep 1
done
sleep 8
echo "== woke up after $(( $(date +%s) - t0 - 10 )) s wall clock"
journalctl -q -o cat -t zenbook-a14-ec --since "@$t0" | grep -E 'slept|SoC|fan at wake' | sed 's/^/   /'
w=$(cat /sys/power/pm_wakeup_irq 2>/dev/null)
echo "== last wakeup IRQ: ${w:-?} $(grep -E "^ *${w:-x}:" /proc/interrupts | awk '{print $(NF-2), $(NF-1), $NF}')"
irq1=$(awk -v i="$IRQ:" '$1 == i {s = 0; for (c = 2; c <= 9; c++) s += $c; print s}' /proc/interrupts)
echo "== dp_hs_phy_1 (IRQ $IRQ) fired $(( irq1 - irq0 )) times during this test"
echo "== kernel warnings since the suspend:"
journalctl -q -k -o cat -p warning --since "@$t0" --until "@$(date +%s)" | sed 's/^/   /' | head -30
echo "== done. a400000.usb wakeup stays disabled until reboot. Log: $LOG"
