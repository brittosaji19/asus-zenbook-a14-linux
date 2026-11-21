#!/bin/sh
# ASUS Zenbook A14 (UX3407QA) front camera - staged runtime test. Nothing is loaded at boot.
#   sudo install/camera-test.sh            stages A-D, stops at the first failure
#   sudo install/camera-test.sh unload     remove the overlay again (camera devices disappear)
# Stage A: overlay -> clock controller, camera regulators, CCI (sensor + CAMSS drivers held back)
# Stage B: sensor driver (power-up + chip ID over CCI)
# Stage C: CAMSS driver (media graph)
# Stage D: libcamera list + capture
# The hold-back lives in /run/modprobe.d (cleared by a reboot). Log: install/camera-test-<time>.log
set -u
KVER=$(uname -r)
HERE=$(cd "$(dirname "$0")" && pwd)
BUNDLE=$(cd "$HERE/.." && pwd)/kernels/$KVER
MODDIR=/lib/modules/$KVER/updates/zenbook-cam
HOLD=/run/modprobe.d/zenbook-cam-hold.conf
LOG=${ZCAM_LOG:-"$HERE/camera-test-$(date +%H%M%S).log"}
die() { echo "STOP: $*"; sync; exit 1; }
[ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }
[ -f "$BUNDLE/SHA256SUMS" ] || { echo "no bundle for the running kernel $KVER in $BUNDLE (zenbook-a14 rebuild $KVER camera)" >&2; exit 1; }

if [ "${1:-}" = unload ]; then
	rm -f "$HOLD"
	modprobe -r ov02c10 qcom_camss i2c_qcom_cci 2>/dev/null
	modprobe -r zenbook_cam_overlay && echo "camera overlay removed"
	exit 0
fi
if [ -z "${ZCAM_TEE:-}" ]; then ZCAM_TEE=1 ZCAM_LOG="$LOG" exec sh "$0" "$@" 2>&1 | tee "$LOG"; exit; fi

T0=$(date "+%Y-%m-%d %H:%M:%S")
klog() { journalctl -k --no-pager -o short-monotonic --since "$T0" | grep -vE 'audit|usb |hub ' | sed 's/^/   | /'; T0=$(date "+%Y-%m-%d %H:%M:%S"); }
drv() { basename "$(readlink "$1/driver" 2>/dev/null)" 2>/dev/null; }
stage_end() { echo "-- kernel log:"; klog; sync; }

echo "== $(date)  $(uname -r)"
(cd "$HERE" && sha256sum -c --quiet SHA256SUMS) || die "bundle checksum mismatch"
(cd "$BUNDLE" && sha256sum -c --quiet SHA256SUMS) || die "$KVER bundle checksum mismatch"
[ -d /sys/module/zenbook_cam_overlay ] && die "overlay already loaded (run: sudo $0 unload)"
rpm -q v4l-utils libcamera-tools >/dev/null 2>&1 || echo "   (v4l-utils / libcamera-tools not installed: stage D limited)"

echo "== modules -> $MODDIR"
install -d "$MODDIR"
install -m644 "$BUNDLE"/modules/*.ko "$MODDIR/"
depmod -a "$KVER"
for m in qcom_camss i2c_qcom_cci ov02c10 zenbook_cam_overlay; do
	p=$(modinfo -k "$KVER" -n $m)
	case "$p" in "$MODDIR"/*) echo "   $m -> $p" ;; *) die "$m resolves to $p" ;; esac
done
command -v restorecon >/dev/null 2>&1 && restorecon -R "$MODDIR"

echo "== camera pins must be unclaimed"
PM=$(ls /sys/kernel/debug/pinctrl/*/pinmux-pins 2>/dev/null | grep -i f100000 | head -n1)
for pin in 100 235 236 237; do
	line=$(grep -E "^pin $pin " "$PM" 2>/dev/null); echo "   $line"
	case "$line" in *UNCLAIMED*|"") ;; *) die "pin $pin already in use" ;; esac
done

echo "== holding back the sensor and CAMSS drivers ($HOLD)"
mkdir -p /run/modprobe.d
printf 'install ov02c10 /bin/false\ninstall qcom_camss /bin/false\n' > "$HOLD"
sync

echo "================ STAGE A: overlay -> camcc, regulators, CCI"
modprobe zenbook_cam_overlay || { stage_end; die "overlay module failed"; }
sleep 5
cc=$(drv /sys/bus/platform/devices/ade0000.clock-controller)
cci=$(drv /sys/bus/platform/devices/ac16000.cci)
echo "   camcc driver: ${cc:-NONE}   cci driver: ${cci:-NONE}"
for r in /sys/class/regulator/regulator.*; do
	case "$(cat "$r/name" 2>/dev/null)" in vreg_l3m_1p8|vreg_l7b_2p8)
		echo "   regulator $(cat "$r/name"): $(cat "$r/state" 2>/dev/null), $(cat "$r/microvolts" 2>/dev/null) uV";; esac
done
adap=$(grep -l 'Qualcomm-CCI' /sys/bus/i2c/devices/i2c-*/name 2>/dev/null | sed 's#/name##' | tr '\n' ' ')
echo "   CCI adapters: ${adap:-NONE}"
sensor=$(ls -d /sys/bus/i2c/devices/*-0036 2>/dev/null | head -n1)
echo "   sensor i2c client: ${sensor:-NONE}"
stage_end
[ -n "$cc" ] && [ -n "$cci" ] && [ -n "$sensor" ] || die "stage A incomplete"

echo "================ STAGE B: sensor driver (power-up, chip ID)"
sed -i '/ov02c10/d' "$HOLD"; sync
modprobe ov02c10 || echo "   modprobe ov02c10 returned an error"
sleep 3
sd=$(drv "$sensor")
echo "   sensor driver: ${sd:-NONE (probe failed or deferred)}"
stage_end
[ -n "$sd" ] || die "stage B: sensor did not bind"

echo "================ STAGE C: CAMSS (media graph)"
rm -f "$HOLD"; sync
modprobe qcom_camss || echo "   modprobe qcom_camss returned an error"
for i in 1 2 3 4 5 6 7 8; do [ -e /dev/media0 ] && break; sleep 1; done
echo "   camss driver: $(drv /sys/bus/platform/devices/acb7000.isp)"
ls /dev/media* /dev/video* 2>/dev/null | tr '\n' ' ' | sed 's/^/   nodes: /'; echo
if command -v media-ctl >/dev/null && [ -e /dev/media0 ]; then
	media-ctl -d /dev/media0 -p 2>&1 | grep -E '^- entity|ov02c10|csiphy|csid|-> "|<- "' | head -40 | sed 's/^/   /'
fi
stage_end
[ -e /dev/media0 ] || die "stage C: no media device"

echo "================ STAGE D: libcamera"
if command -v cam >/dev/null; then
	runuser -u "${SUDO_USER:-root}" -- cam -l 2>&1 | sed 's/^/   /'; sync
	runuser -u "${SUDO_USER:-root}" -- timeout 20 cam -c 1 --capture=30 2>&1 | tail -8 | sed 's/^/   /'
fi
stage_end
echo
echo "Done. Log: $LOG   (overlay stays loaded; remove with: sudo $0 unload)"
