#!/bin/bash
# Read-only EC probe, then a ~75 s awake test of the sleep notifications. Nothing persists.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); TOOL=$HERE/../zenbook-a14-ec; LOG=$HERE/ec-test.log
[ $EUID -eq 0 ] || { echo "run with sudo"; exit 1; }
exec > >(tee "$LOG") 2>&1
echo "== $(date)  kernel $(uname -r)  BIOS $(cat /sys/class/dmi/id/bios_version)  mem_sleep: $(cat /sys/power/mem_sleep)"
python3 -I "$TOOL" status || { echo "EC probe FAILED - stopped before sending anything"; exit 1; }
echo "== SoC sleep counters (qcom_stats)"
python3 -I "$TOOL" socstats || echo "(qcom_stats unavailable)"
python3 -I "$TOOL" selftest
