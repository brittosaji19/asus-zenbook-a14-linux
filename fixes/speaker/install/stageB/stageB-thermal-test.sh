#!/bin/sh
# STAGE B closed-loop thermal test (thermaltest-cal topology: protection target 50 C).
#   sudo install/stageB/stageB-thermal-test.sh
# Plays ~70 s of pink noise (80 Hz high-pass, -12 dBFS rms, about 0.4 W: fairly loud) on the
# speakers at 100 % volume, while thermal_monitor.py independently tracks both coil temperatures
# from the 16 Hz pilot. Expected: the DSP starts attenuating when the coils reach ~50 C and holds
# them there. Even with NO protection the coils would settle around 55-60 C (rated 100 C).
# Aborts playback above 70 C or if the V/I feedback is lost. Restores volume and service afterwards.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPTS=$(cd "$HERE/../../scripts" && pwd)
STATE=/var/lib/zenbook-sp
SINK=alsa_output.platform-sound.HiFi__Speaker__sink
WAV=/run/zenbook-sp-pink.wav
OUT=$(cd "$HERE/../.." && pwd)/calib
die() { echo "ERROR: $*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || die "run with sudo"
USER_NAME=${SUDO_USER:-}; [ -n "$USER_NAME" ] || die "run via sudo from the desktop user"
U=$(id -u "$USER_NAME"); UHOME=$(getent passwd "$USER_NAME" | cut -d: -f6)
asuser() { runuser -u "$USER_NAME" -- env XDG_RUNTIME_DIR=/run/user/$U HOME="$UHOME" "$@"; }
card=""; for c in /proc/asound/card[0-9]*; do [ "$(cat "$c/id")" = X1E80100ASUSZen ] && card=${c##*card}; done
[ -n "$card" ] || die "card not found"

echo "== preconditions"
[ -e "$STATE/stageB" ] || die "stage B not enabled"
[ "$(cat "$STATE/variant")" = thermaltest-cal ] || die "the thermaltest-cal topology must be selected for this test"
journalctl -k -b --no-pager | grep -q "speaker protection active" || die "kernel did not activate speaker protection (see dmesg)"
[ "$(cat /sys/module/snd_soc_wsa884x/parameters/pa_dre_gain)" = Y ] || die "pa_dre_gain not set"
dmax=$(amixer -D hw:$card cget name='WSA WSA_RX0 Digital Volume' | grep -oE 'max=[0-9]+')
pmax=$(amixer -D hw:$card cget name='SpkrLeft PA Volume' | grep -oE 'max=[0-9]+')
[ "$dmax" = max=84 ] || die "digital volume limit is $dmax, expected max=84"
echo "   protection active, pa_dre_gain=Y, digital volume $dmax (0 dB), PA $pmax"
asuser wpctl inspect @DEFAULT_AUDIO_SINK@ 2>/dev/null | grep -q "node.name = \"$SINK\"" || die "default sink is not the speakers"
mkdir -p "$OUT"; chown "$USER_NAME:" "$OUT"

echo "== generating pink noise"
python3 -I - "$WAV" <<'EOF'
import math, random, struct, sys, wave
r, secs = 48000, 70
random.seed(1)
b0 = b1 = b2 = 0.0
x = []
for _ in range(r * secs):
    w = random.uniform(-1, 1)
    b0 = 0.99765 * b0 + w * 0.0990460; b1 = 0.96300 * b1 + w * 0.2965164; b2 = 0.57000 * b2 + w * 1.0526913
    x.append(b0 + b1 + b2 + w * 0.1848)
# 2nd order high-pass at 80 Hz (RBJ biquad, Q 0.707)
w0 = 2 * math.pi * 80 / r; al = math.sin(w0) / (2 * 0.7071); c = math.cos(w0)
b = [(1 + c) / 2, -(1 + c), (1 + c) / 2]; a = [1 + al, -2 * c, 1 - al]
b = [v / a[0] for v in b]; a1, a2 = a[1] / a[0], a[2] / a[0]
y = []; x1 = x2 = y1 = y2 = 0.0
for s in x:
    o = b[0] * s + b[1] * x1 + b[2] * x2 - a1 * y1 - a2 * y2
    x2, x1, y2, y1 = x1, s, y1, o; y.append(o)
rms = math.sqrt(sum(v * v for v in y[r:]) / (len(y) - r))
g = (0.7071 * 10 ** (-12 / 20)) / rms
fade = r // 2
pcm = []
for n, v in enumerate(y):
    e = min(1.0, n / fade, (len(y) - n) / fade)
    pcm.append(max(-32767, min(32767, int(v * g * e * 32767))))
with wave.open(sys.argv[1], "wb") as f:
    f.setnchannels(2); f.setsampwidth(2); f.setframerate(r)
    f.writeframes(b"".join(struct.pack("<hh", s, s) for s in pcm))
print(f"   pink noise -12 dBFS rms, peak {20 * math.log10(max(abs(s) for s in pcm) / 32767):.1f} dBFS")
EOF
chmod 644 "$WAV"

amp_temps() {
	for h in /sys/class/hwmon/hwmon*; do
		[ "$(cat "$h/name" 2>/dev/null)" = wsa884x ] || continue
		d=$(readlink -f "$h/device"); t=""; i=0
		until t=$(cat "$h/temp1_input" 2>/dev/null) || [ $i -ge 30 ]; do sleep 0.5; i=$((i+1)); done
		printf '%s=%s ' "${d##*:}" "$([ -n "$t" ] && echo $((t / 1000))C || echo n/a)"
	done
}
echo "   amp temperatures (idle): $(amp_temps)"

oldvol=$(asuser wpctl get-volume @DEFAULT_AUDIO_SINK@ | awk '{print $2}')
olddig=$(amixer -D hw:$card cget name='WSA WSA_RX0 Digital Volume' | sed -n 's/.*: values=\([0-9]*\).*/\1/p')
restore() {
	asuser wpctl set-volume @DEFAULT_AUDIO_SINK@ "${oldvol:-0.4}" 2>/dev/null
	amixer -q -D hw:$card cset name='WSA WSA_RX0 Digital Volume' "${olddig:-81}"
	amixer -q -D hw:$card cset name='WSA WSA_RX1 Digital Volume' "${olddig:-81}"
	systemctl start spkr-vi-feedback
	rm -f "$WAV"
	echo "== restored: speaker volume ${oldvol:-0.4}, WSA digital volume ${olddig:-81}, V/I feedback service restarted"
}
trap restore EXIT
systemctl stop spkr-vi-feedback
amixer -q -D hw:$card cset name='WSA WSA_RX0 Digital Volume' 84
amixer -q -D hw:$card cset name='WSA WSA_RX1 Digital Volume' 84
echo "   WSA digital volume: $olddig -> 84 (0 dB, the protection model's gain)"
asuser wpctl set-volume @DEFAULT_AUDIO_SINK@ 1.0

raw="$OUT/thermal-$(date +%H%M%S).raw"
echo "== playing (about 70 s)"
asuser pw-play --target "$SINK" "$WAV" &
play=$!
i=0; until grep -q '^state: RUNNING' /proc/asound/card$card/pcm1p/sub0/status 2>/dev/null || [ $i -ge 30 ]; do sleep 0.1; i=$((i+1)); done
sleep 0.5
amixer -q -D hw:$card cset name="WSA WSA_AIF_VI Mixer WSA_SPKR_VI_1" 1
amixer -q -D hw:$card cset name="WSA WSA_AIF_VI Mixer WSA_SPKR_VI_2" 1
amixer -q -D hw:$card cset name="MultiMedia5 Mixer WSA_CODEC_DMA_TX_0" 1
arecord -q -D hw:$card,4 -c 2 -r 48000 -f S32_LE -t raw -d 67 "$raw" &
rec=$!
python3 -I "$SCRIPTS/thermal_monitor.py" "$raw" "$play" --abort-temp 70 --duration 75
kill "$play" 2>/dev/null; wait "$play" 2>/dev/null; wait "$rec" 2>/dev/null
chown "$USER_NAME:" "$raw"
echo "   amp temperatures after: $(amp_temps)"
echo "== kernel messages during the test"
journalctl -k -b --no-pager --since "-2min" | grep -iE 'q6apm|apm|wsa884x|soundwire|error|fail|clash|parity' | tail -6
