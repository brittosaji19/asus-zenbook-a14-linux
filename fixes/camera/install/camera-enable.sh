#!/bin/sh
# Enable the Zenbook A14 front camera permanently for the running kernel, then reboot.
# The patched modules come from ../kernels/<running kernel>/ (zenbook-a14 rebuild).
#  - patched modules in /lib/modules/<kver>/updates/zenbook-cam (camss Purwa, cci, ov02c10 + LED)
#  - /etc/modules-load.d/zenbook-cam.conf: load the camera overlay at boot
#  - /etc/udev/rules.d/90-zenbook-a14-camera-led.rules: privacy LED follows the sensor power
# If a boot ever hangs: in GRUB press 'e' and add  modprobe.blacklist=zenbook_cam_overlay
# to the linux line (or boot 7.2.14), then run camera-disable.sh.
set -eu
KVER=$(uname -r)
HERE=$(cd "$(dirname "$0")" && pwd)
BUNDLE=$(cd "$HERE/.." && pwd)/kernels/$KVER
MODDIR=/lib/modules/$KVER/updates/zenbook-cam
[ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }
[ -f "$BUNDLE/SHA256SUMS" ] || { echo "no bundle for the running kernel $KVER in $BUNDLE (zenbook-a14 rebuild $KVER camera)" >&2; exit 1; }
(cd "$HERE" && sha256sum -c --quiet SHA256SUMS)
(cd "$BUNDLE" && sha256sum -c --quiet SHA256SUMS)
install -d "$MODDIR"
install -m644 "$BUNDLE"/modules/*.ko "$MODDIR/"
depmod -a "$KVER"
for m in qcom_camss i2c_qcom_cci ov02c10 zenbook_cam_overlay; do
	case "$(modinfo -k "$KVER" -n $m)" in "$MODDIR"/*) ;; *) echo "ERROR: $m not from $MODDIR"; exit 1 ;; esac
done
modinfo -k "$KVER" "$MODDIR/ov02c10.ko" >/dev/null
printf '# Zenbook A14 front camera (runtime DT overlay); remove this file to disable\nzenbook_cam_overlay\n' > /etc/modules-load.d/zenbook-cam.conf
install -m644 "$HERE/90-zenbook-a14-camera-led.rules" /etc/udev/rules.d/
rm -f /run/modprobe.d/zenbook-cam-hold.conf
command -v restorecon >/dev/null 2>&1 && restorecon -R "$MODDIR" /etc/modules-load.d/zenbook-cam.conf /etc/udev/rules.d/90-zenbook-a14-camera-led.rules
udevadm control --reload
echo "Camera enabled at boot. Reboot now: sudo systemctl reboot"
