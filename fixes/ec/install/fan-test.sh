#!/bin/bash
# ~2 min: push the real CPU temperature to the EC for 90 s while logging the fan, then
# put the boot value (75 degC) back and log 20 s more. Nothing persists.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); TOOL=$HERE/../zenbook-a14-ec; LOG=$HERE/fan-test.log
[ $EUID -eq 0 ] || { echo "run with sudo"; exit 1; }
systemctl -q is-active zenbook-a14-ec-temp.service && { echo "temp service already running; this test is for before zenbook-a14 enable ec"; exit 1; }
exec > >(tee "$LOG") 2>&1
echo "== $(date)  kernel $(uname -r)  BIOS $(cat /sys/class/dmi/id/bios_version)"
python3 -I "$TOOL" status || { echo "EC probe FAILED - stopped before sending anything"; exit 1; }
echo "== 90 s: EC gets the real temperature (fan should slow down or stop)"
python3 -I "$TOOL" temp-daemon --verbose --duration 90
echo "== 20 s after writing 75 back (fan should speed up again)"
python3 -I "$TOOL" fanwatch 20
