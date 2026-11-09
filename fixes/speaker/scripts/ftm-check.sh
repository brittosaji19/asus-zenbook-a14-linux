#!/bin/sh
# Stage A1 verification (FTM topology installed): read the DSP's own coil resistance measurement
# and cross-check the raw V/I feedback. Volume ceiling stays in place.
#   sudo scripts/ftm-check.sh
# Plays 6 s of digital silence (FTM measures during silence) then 6 s of a 1 kHz tone at -18 dBFS
# through the normal "Speakers" sink, as the desktop user.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
USER_NAME=${SUDO_USER:-britto}
USER_ID=$(id -u "$USER_NAME")
WAV=/run/zenbook-sp-ftm-check.wav
PARAM=/sys/kernel/debug/q6apm/param
[ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }
[ "$(cat /var/lib/zenbook-sp/variant 2>/dev/null)" = ftm ] || echo "WARNING: installed variant is not ftm"
[ -e "$PARAM" ] || { echo "no $PARAM (debugfs or patched snd-q6apm missing)" >&2; exit 1; }

python3 -I - "$WAV" <<'EOF'
import math, struct, sys, wave
rate = 48000
amp = 10 ** (-18 / 20) * 32767
frames = [0] * (6 * rate) + [int(amp * math.sin(2 * math.pi * 1000 * n / rate)) for n in range(6 * rate)]
with wave.open(sys.argv[1], "wb") as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(rate)
    w.writeframes(b"".join(struct.pack("<hh", s, s) for s in frames))
EOF
chmod 644 "$WAV"

echo "== playing 6 s silence + 6 s 1 kHz tone (-18 dBFS) on the speakers"
runuser -u "$USER_NAME" -- env XDG_RUNTIME_DIR=/run/user/$USER_ID \
	pw-play --target zenbook_a14_speaker_dsp "$WAV" &
play=$!

sleep 5.5
echo "== DSP factory-test result (SP VI 0x61a3, PARAM_ID_SP_TH_VI_FTM_PARAMS 0x080011FA)"
if echo "get 0x61a3 0x080011FA 28" > "$PARAM"; then
	raw=$(cat "$PARAM")
	echo "   raw: $raw"
	python3 -I - $raw <<'EOF'
import sys
w = [int(x, 16) for x in sys.argv[1:]]
# [status][iid][pid][size][err] then num_ch, per channel {rDC q24, temp q22, status}
s32 = lambda v: v - (1 << 32) if v & 0x80000000 else v
if len(w) >= 6:
    print(f"   rsp status={w[0]:#x} iid={w[1]:#x} pid={w[2]:#x} size={w[3]} err={w[4]:#x} num_ch={w[5]}")
    names = {0: "incomplete", 1: "success", 2: "failed"}
    for c in range(min(w[5], 2)):
        r, t, st = w[6 + 3 * c: 9 + 3 * c]
        print(f"   {'left ' if c == 0 else 'right'}: R = {s32(r) / 2**24:.3f} Ohm, T = {s32(t) / 2**22:.1f} C, "
              f"status {st} ({names.get(st, '?')})")
EOF
else
	echo "   GET failed (see dmesg)"
fi

sleep 2
echo "== independent check from the raw V/I samples during the tone"
python3 -I "$HERE/vi_check.py" 3.5

wait "$play"
rm -f "$WAV"
echo "== service journal (this boot, last lines)"
journalctl -u spkr-vi-feedback -b --no-pager | tail -6
echo "== kernel messages since boot about q6apm / SP / wsa884x errors"
journalctl -k -b --no-pager | grep -iE 'q6apm|apm|speaker|wsa884x|soundwire.*(err|fail|clash|parity)' | tail -8
