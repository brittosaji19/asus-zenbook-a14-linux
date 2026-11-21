#!/bin/sh
# STAGE B: lift the speaker volume ceiling, with the CALIBRATED DSP speaker protection.
#   sudo install/stageB/stageB-enable.sh [thermaltest-cal|production-cal80|production-cal]
#   (default thermaltest-cal; production-cal80 = 80 C target, recommended; production-cal = vendor 90 C)
# Requires stage A (install.sh) to be installed. Reboot afterwards.
# The machine driver comes from ../../kernels/<running kernel>/stageB/ (zenbook-a14 rebuild).
#  - machine driver with the 0 dB digital volume cap under protection
#  - calibrated topology (R0 7.418 / 7.590 Ohm @ 41 / 40 C, measured on this laptop)
#  - modprobe: speaker_protection=1 (PA limit lifted), pa_dre_gain=1 (vendor G_21_DB ceiling)
#  - PipeWire (as the desktop user): software volume on the built-in card, the +6 dB limiter
#    filter disabled, speaker volume preset to 40 % (the same slider position is much louder now)
# Undo: sudo install/stageB/stageB-disable.sh, then reboot.
set -eu
KVER=$(uname -r)
HERE=$(cd "$(dirname "$0")" && pwd)
BUNDLE=$(cd "$HERE/../.." && pwd)/kernels/$KVER
PREFIX=/usr/local/lib/zenbook-sp
STATE=/var/lib/zenbook-sp
MODDIR=/lib/modules/$KVER/updates/zenbook-sp
FWDIR=/lib/firmware/updates/qcom/x1e80100
FWNAME=X1E80100-ASUS-Zenbook-A14-sp-tplg.bin
CONF=/etc/modprobe.d/zenbook-sp.conf
VARIANT=${1:-thermaltest-cal}
die() { echo "ERROR: $*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "run with sudo"
[ -f "$BUNDLE/stageB/snd-soc-x1e80100.ko" ] || die "no stage B bundle for the running kernel $KVER in $BUNDLE (zenbook-a14 rebuild $KVER speaker)"
[ -e "$STATE/installed" ] || die "stage A is not installed"
case "$VARIANT" in thermaltest-cal|production-cal80|production-cal) ;; *) die "variant: thermaltest-cal, production-cal80 or production-cal" ;; esac
USER_NAME=${SUDO_USER:-}
[ -n "$USER_NAME" ] && [ "$USER_NAME" != root ] || die "run via sudo from the desktop user"
USER_ID=$(id -u "$USER_NAME")
UHOME=$(getent passwd "$USER_NAME" | cut -d: -f6)
(cd "$HERE" && sha256sum -c --quiet SHA256SUMS) || die "stage B bundle checksum mismatch"
(cd "$BUNDLE" && sha256sum -c --quiet SHA256SUMS) || die "$KVER bundle checksum mismatch"
[ "$(modinfo -F vermagic "$BUNDLE/stageB/snd-soc-x1e80100.ko" | cut -d' ' -f1)" = "$KVER" ] || die "stage B machine driver is not built for $KVER"
asuser() { runuser -u "$USER_NAME" -- env XDG_RUNTIME_DIR=/run/user/$USER_ID HOME="$UHOME" "$@"; }

echo "== kernel side"
install -m644 "$BUNDLE/stageB/snd-soc-x1e80100.ko" "$MODDIR/"
depmod -a "$KVER"
case "$(modinfo -k "$KVER" -n snd_soc_x1e80100)" in "$MODDIR"/*) ;; *) die "snd_soc_x1e80100 not from $MODDIR" ;; esac
modinfo -k "$KVER" -F parm snd_soc_x1e80100 | grep -q speaker_protection || die "module lacks speaker_protection"
install -m644 "$HERE/thermaltest-cal.bin" "$HERE/production-cal80.bin" "$HERE/production-cal.bin" "$PREFIX/tplg/"
install -m644 "$PREFIX/tplg/$VARIANT.bin" "$FWDIR/$FWNAME"
echo "$VARIANT" > "$STATE/variant"
install -m644 "$HERE/zenbook-sp.conf" "$CONF"
touch "$STATE/stageB"
command -v restorecon >/dev/null 2>&1 && restorecon -R "$MODDIR" "$FWDIR" "$PREFIX" "$CONF" || true
echo "   topology: $VARIANT; $CONF:"; sed 's/^/     /' "$CONF"

echo "== PipeWire side (as $USER_NAME)"
WPD="$UHOME/.config/wireplumber/wireplumber.conf.d"
asuser mkdir -p "$WPD" "$UHOME/.config/wireplumber/disabled-by-zenbook-sp"
if [ -e "$WPD/60-zenbook-a14-speaker-dsp.conf" ]; then
	asuser mv "$WPD/60-zenbook-a14-speaker-dsp.conf" "$UHOME/.config/wireplumber/disabled-by-zenbook-sp/"
	echo "   +6 dB limiter filter disabled (kept in ~/.config/wireplumber/disabled-by-zenbook-sp/)"
fi
asuser cp "$HERE/61-zenbook-a14-softmixer.conf" "$WPD/"
dev=$(asuser pw-dump 2>/dev/null | python3 -I -c '
import json, sys
for o in json.load(sys.stdin):
    p = (o.get("info") or {}).get("props") or {}
    if p.get("device.name") == "alsa_card.platform-sound": print(o["id"]); break')
idx=$(asuser pw-dump "$dev" 2>/dev/null | python3 -I -c '
import json, sys
for r in json.load(sys.stdin)[0]["info"]["params"].get("Route", []):
    if r.get("name") == "[Out] Speaker": print(r["index"], r["device"]); break')
if [ -n "$dev" ] && [ -n "$idx" ]; then
	set -- $idx
	asuser pw-cli set-param "$dev" Route "{ index: $1, device: $2, props: { mute: false, channelVolumes: [ 0.064, 0.064 ] }, save: true }" >/dev/null 2>&1 || true
	echo "   speaker volume preset to 40 %"
else
	echo "   WARNING: could not preset the speaker volume: turn it DOWN before playing anything after the reboot"
fi

echo
echo "Stage B enabled ($VARIANT). Reboot now:  sudo systemctl reboot"
echo "After the reboot keep the volume low until the thermal test has passed."
