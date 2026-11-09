#!/bin/sh
# Disable the Zenbook A14 front camera setup (back to stock Fedora: no camera). Reboot afterwards.
KVER=7.2.15-200.fc44.aarch64
[ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }
rm -f /etc/modules-load.d/zenbook-cam.conf /etc/udev/rules.d/90-zenbook-a14-camera-led.rules /run/modprobe.d/zenbook-cam-hold.conf
rm -rf /lib/modules/$KVER/updates/zenbook-cam
depmod -a "$KVER"
udevadm control --reload
echo "Camera setup removed; reboot to finish: sudo systemctl reboot"
