#!/bin/bash
# Load zenbook_lid_fix.ko for this boot only (nothing persists) and log the result.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); KO=$HERE/../kernels/$(uname -r)/zenbook_lid_fix.ko; LOG=$HERE/lid-test.log
[ $EUID -eq 0 ] || { echo "run with sudo"; exit 1; }
exec > >(tee "$LOG") 2>&1
echo "== $(date)  kernel $(uname -r)"
want=$(modinfo -F vermagic "$KO" | awk '{print $1}')
[ "$want" = "$(uname -r)" ] || { echo "no module for $(uname -r) - zenbook-a14 rebuild $(uname -r) lid"; exit 1; }
grep ' lid$' /proc/interrupts
if lsmod | grep -q '^zenbook_lid_fix'; then echo "already loaded"; else
  insmod "$KO" || { echo "insmod FAILED"; dmesg | grep zenbook_lid_fix | tail -5; exit 1; }
fi
dmesg | grep zenbook_lid_fix | tail -5
echo "OK - now close the lid ~10 s, open it, and repeat once. Undo: sudo rmmod zenbook_lid_fix (or reboot)"
