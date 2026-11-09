#!/bin/sh
# Remove the Zenbook A14 speaker protection setup and restore stock Fedora audio.
# Safe to run on a partial install. Reboot afterwards.
set -u
KVER=7.2.15-200.fc44.aarch64
PREFIX=/usr/local/lib/zenbook-sp
STATE=/var/lib/zenbook-sp
MODDIR=/lib/modules/$KVER/updates/zenbook-sp
FWDIR=/lib/firmware/updates/qcom/x1e80100
FWNAME=X1E80100-ASUS-Zenbook-A14-sp-tplg.bin
[ "$(id -u)" -eq 0 ] || { echo "run as root" >&2; exit 1; }

systemctl disable --now spkr-vi-feedback.service 2>/dev/null
rm -f /etc/systemd/system/spkr-vi-feedback.service /usr/local/lib/spkr-vi-feedback.sh
systemctl daemon-reload
rm -f /etc/modprobe.d/zenbook-sp.conf /etc/modprobe.d/zenbook-sp-overlay.conf
rm -f "$FWDIR/$FWNAME"

rm -rf "$MODDIR"
depmod -a "$KVER"
echo "patched modules removed; snd_soc_x1e80100 -> $(modinfo -k "$KVER" -n snd_soc_x1e80100)"

if [ -e "$STATE/initrd-rebuilt" ]; then
	dracut -f --kver "$KVER" && echo "initramfs rebuilt with the stock modules"
fi

command -v restorecon >/dev/null 2>&1 && restorecon -R /lib/modules/"$KVER" 2>/dev/null
mv "$STATE" "$STATE.removed-$(date +%Y%m%d-%H%M%S)" 2>/dev/null
rm -rf "$PREFIX"
echo "Uninstalled. Reboot to return to stock audio:  sudo systemctl reboot"
