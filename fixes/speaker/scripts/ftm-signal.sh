#!/bin/sh
# Stage A1 cross-check (FTM topology installed, volume ceiling in place).
#   sudo scripts/ftm-signal.sh
# Twice: plays a 100 Hz tone (-3 dBFS) for 14 s, so the SP pilot tone is active during the DSP
# factory-test window, through the normal
# "Speakers" sink, captures the raw V/I feedback itself (the service is stopped meanwhile and
# restarted at the end), polls the DSP factory-test result every second, then runs a lock-in
# impedance analysis (vi_lockin.py). Records the amplifier temperatures as the reference.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
USER_NAME=${SUDO_USER:-britto}
USER_ID=$(id -u "$USER_NAME")
WAV=/run/zenbook-sp-ftm-signal.wav
PARAM=/sys/kernel/debug/q6apm/param
OUT=/home/$USER_NAME/playground/zenbook-a14-speaker-protection/calib
[ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }
[ -e "$PARAM" ] || { echo "no $PARAM" >&2; exit 1; }
card=""
for c in /proc/asound/card[0-9]*; do [ "$(cat "$c/id")" = X1E80100ASUSZen ] && card=${c##*card}; done
[ -n "$card" ] || { echo "card not found" >&2; exit 1; }
mkdir -p "$OUT"; chown "$USER_NAME:" "$OUT"

amp_temps() {	# the driver only reads the sensor while the amplifier is off: retry up to 15 s
	for h in /sys/class/hwmon/hwmon*; do
		[ "$(cat "$h/name" 2>/dev/null)" = wsa884x ] || continue
		d=$(readlink -f "$h/device"); t=""; i=0
		until t=$(cat "$h/temp1_input" 2>/dev/null) || [ $i -ge 30 ]; do sleep 0.5; i=$((i+1)); done
		printf '%s=%s ' "${d##*:}" "$([ -n "$t" ] && echo $((t / 1000))C || echo n/a)"
	done
}
ftm() {
	echo "get 0x61a3 0x080011FA 28" > "$PARAM" 2>/dev/null || { echo "GET failed"; return; }
	python3 -I -c '
import sys
w = [int(x, 16) for x in sys.argv[1:]]
s = lambda v: v - (1 << 32) if v & 0x80000000 else v
print(" | ".join(f"{n}: R={s(w[6+3*c])/2**24:.3f} T={s(w[7+3*c])/2**22:5.1f} st={w[8+3*c]}" for c, n in ((0, "L"), (1, "R"))))
' $(cat "$PARAM")
}

python3 -I - "$WAV" <<'EOF'
import math, struct, sys, wave
r = 48000
tone = lambda f, db, s: [int(10 ** (db / 20) * 32767 * math.sin(2 * math.pi * f * n / r)) for n in range(int(s * r))]
frames = tone(100, -3, 14)
with wave.open(sys.argv[1], "wb") as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(r)
    w.writeframes(b"".join(struct.pack("<hh", s, s) for s in frames))
EOF
chmod 644 "$WAV"

systemctl stop spkr-vi-feedback
trap 'systemctl start spkr-vi-feedback' EXIT
for run in 1 2; do
	raw="$OUT/vi-sig$run-$(date +%H%M%S).raw"
	echo "==== run $run   amp temperatures (idle): $(amp_temps)"
	runuser -u "$USER_NAME" -- env XDG_RUNTIME_DIR=/run/user/$USER_ID pw-play --target zenbook_a14_speaker_dsp "$WAV" &
	play=$!
	i=0; until grep -q '^state: RUNNING' /proc/asound/card$card/pcm1p/sub0/status 2>/dev/null || [ $i -ge 30 ]; do sleep 0.1; i=$((i+1)); done
	sleep 0.5
	amixer -q -D hw:$card cset name="WSA WSA_AIF_VI Mixer WSA_SPKR_VI_1" 1
	amixer -q -D hw:$card cset name="WSA WSA_AIF_VI Mixer WSA_SPKR_VI_2" 1
	amixer -q -D hw:$card cset name="MultiMedia5 Mixer WSA_CODEC_DMA_TX_0" 1
	arecord -q -D hw:$card,4 -c 2 -r 48000 -f S32_LE -t raw -d 13 "$raw" &
	rec=$!
	for t in 1 2 3 4 5 6 7; do sleep 1; echo "  t=${t}s FTM  $(ftm)"; done
	wait $rec; wait $play
	chown "$USER_NAME:" "$raw"
	python3 -I "$HERE/pilot_r.py" "$raw" 2 11
	[ $run -eq 1 ] && sleep 6
done
rm -f "$WAV"
echo "==== raw captures and full analysis: $OUT  (python3 $HERE/vi_lockin.py <file>)"
journalctl -k -b --no-pager --since "-2min" | grep -iE 'q6apm|apm|wsa884x|soundwire|error|fail' | tail -5
