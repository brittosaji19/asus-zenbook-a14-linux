#!/bin/sh
# Remove the Zenbook A14 speaker protection setup (for every kernel it was added to) and restore
# stock Fedora audio. Safe to run on a partial install. Reboot afterwards.
set -u
PREFIX=/usr/local/lib/zenbook-sp
STATE=/var/lib/zenbook-sp
FWDIR=/lib/firmware/updates/qcom/x1e80100
FWNAME=X1E80100-ASUS-Zenbook-A14-sp-tplg.bin
[ "$(id -u)" -eq 0 ] || { echo "run as root" >&2; exit 1; }

systemctl disable --now spkr-vi-feedback.service 2>/dev/null
# a card profile the service switched off and couldn't restore yet (see spkr-vi-feedback.sh):
# left off, WirePlumber would bring the card up with no audio device at every login
PROFILE_OFF=/var/lib/spkr-vi-feedback/profile-off
if [ -s "$PROFILE_OFF" ] && read -r ruser ruid rcard rprof < "$PROFILE_OFF"; then
	if runuser -u "$ruser" -- env XDG_RUNTIME_DIR="/run/user/$ruid" pactl set-card-profile "$rcard" "$rprof" 2>/dev/null; then
		echo "audio card profile restored: $rprof"
	else
		echo "NOTE: the audio card profile is still off. As $ruser, run: pactl set-card-profile $rcard \"$rprof\""
	fi
	rm -f "$PROFILE_OFF"
fi
rm -f /etc/systemd/system/spkr-vi-feedback.service /usr/local/lib/spkr-vi-feedback.sh
systemctl daemon-reload
rm -f /etc/modprobe.d/zenbook-sp.conf /etc/modprobe.d/zenbook-sp-overlay.conf
rm -f "$FWDIR/$FWNAME"

for d in /lib/modules/*/updates/zenbook-sp; do
	[ -d "$d" ] || continue
	k=${d#/lib/modules/}
	k=${k%%/*}
	rm -rf "$d"
	[ -d "/lib/modules/$k/kernel" ] || continue	# the kernel itself is already gone
	depmod -a "$k"
	echo "$k: patched modules removed; snd_soc_x1e80100 -> $(modinfo -k "$k" -n snd_soc_x1e80100)"
	# initrd-rebuilt (no version) was written by the 7.2.15 bundle
	if [ -e "$STATE/initrd-rebuilt-$k" ] || [ -e "$STATE/initrd-rebuilt" ]; then
		dracut -f --kver "$k" && echo "$k: initramfs rebuilt with the stock modules"
	fi
	command -v restorecon >/dev/null 2>&1 && restorecon -R "/lib/modules/$k" 2>/dev/null
done

mv "$STATE" "$STATE.removed-$(date +%Y%m%d-%H%M%S)" 2>/dev/null
rm -rf "$PREFIX"
echo "Uninstalled. Reboot to return to stock audio:  sudo systemctl reboot"
