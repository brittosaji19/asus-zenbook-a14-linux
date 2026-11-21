#!/bin/bash
# ~4 min, nothing persists: 15 s idle + 120 s full CPU load + ~65 s cool-down with the real
# temperature pushed every 2 s. Ends with 75 degC given back (the boot state).
# The load is killed if any CPU/GPU zone reaches 95 degC (GPU passive trip; CPU critical is 115).
set -u
HERE=$(cd "$(dirname "$0")" && pwd); TOOL=$HERE/../zenbook-a14-ec; LOG=$HERE/fan-load-test.log
[ $EUID -eq 0 ] || { echo "run with sudo"; exit 1; }
systemctl -q is-active zenbook-a14-ec-temp.service && { echo "temp service already running; this test is for before zenbook-a14 enable ec"; exit 1; }
exec > >(tee "$LOG") 2>&1

LOAD=(); DAEMON=
cleanup() { kill "${LOAD[@]}" $DAEMON 2>/dev/null; wait 2>/dev/null; }
trap cleanup EXIT
maxtemp() {
  local m=0 t z
  for z in /sys/class/thermal/thermal_zone*; do
    case $(cat $z/type) in cpu*|gpuss*) t=$(cat $z/temp 2>/dev/null) || continue; [ "${t:-0}" -gt $m ] && m=$t;; esac
  done
  echo $((m / 1000))
}

echo "== $(date)  kernel $(uname -r)  BIOS $(cat /sys/class/dmi/id/bios_version)"
python3 -I "$TOOL" status || { echo "EC probe FAILED - stopped before sending anything"; exit 1; }

echo "== real temperature every 2 s; 15 s idle, then $(nproc) cores at 100% for 120 s, then cool-down"
python3 -I "$TOOL" temp-daemon --verbose --duration 200 &
DAEMON=$!
sleep 15
echo "-- load ON  $(date +%T)"
for i in $(seq "$(nproc)"); do timeout 120 sh -c 'while :; do :; done' & LOAD+=($!); done
end=$((SECONDS + 120))
while [ $SECONDS -lt $end ]; do
  t=$(maxtemp)
  if [ "$t" -ge 95 ]; then echo "!! $t degC: stopping the load early"; kill "${LOAD[@]}" 2>/dev/null; break; fi
  sleep 1
done
wait "${LOAD[@]}" 2>/dev/null; LOAD=()
echo "-- load OFF $(date +%T), max now $(maxtemp) degC"
wait $DAEMON; DAEMON=
echo "== done (EC back at 75 degC, as at boot)"
