#!/bin/sh
# Undo stage B: restore the kernel's speaker volume ceiling (protection topology stays, calibrated)
# and the PipeWire setup from before (hardware volume, +6 dB limiter filter). Reboot afterwards.
set -u
STATE=/var/lib/zenbook-sp
PREFIX=/usr/local/lib/zenbook-sp
FWDIR=/lib/firmware/updates/qcom/x1e80100
FWNAME=X1E80100-ASUS-Zenbook-A14-sp-tplg.bin
[ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }
rm -f /etc/modprobe.d/zenbook-sp.conf
[ -e "$PREFIX/tplg/production-cal80.bin" ] && install -m644 "$PREFIX/tplg/production-cal80.bin" "$FWDIR/$FWNAME" &&
	echo production-cal80 > "$STATE/variant"
rm -f "$STATE/stageB"
USER_NAME=${SUDO_USER:-}
if [ -n "$USER_NAME" ] && [ "$USER_NAME" != root ]; then
	UHOME=$(getent passwd "$USER_NAME" | cut -d: -f6)
	U=$(id -u "$USER_NAME")
	asuser() { runuser -u "$USER_NAME" -- env XDG_RUNTIME_DIR=/run/user/$U HOME="$UHOME" "$@"; }
	WPD="$UHOME/.config/wireplumber/wireplumber.conf.d"
	asuser rm -f "$WPD/61-zenbook-a14-softmixer.conf"
	[ -e "$UHOME/.config/wireplumber/disabled-by-zenbook-sp/60-zenbook-a14-speaker-dsp.conf" ] &&
		asuser mv "$UHOME/.config/wireplumber/disabled-by-zenbook-sp/60-zenbook-a14-speaker-dsp.conf" "$WPD/"
	# the limiter filter expects the (hidden) speaker route at 100 %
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
		asuser pw-cli set-param "$dev" Route "{ index: $1, device: $2, props: { mute: false, channelVolumes: [ 1.0, 1.0 ] }, save: true }" >/dev/null 2>&1 || true
	fi
fi
echo "Stage B disabled: volume ceiling restored after a reboot (sudo systemctl reboot)."
