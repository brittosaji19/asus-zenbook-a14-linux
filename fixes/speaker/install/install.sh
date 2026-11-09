#!/bin/sh
# ASUS Zenbook A14 (UX3407QA) DSP speaker protection - STAGE A install.
#
# Installs the patched audio modules, the runtime V/I feedback device tree overlay module
# (the boot DTB is embedded in vmlinuz by systemd-stub, so no boot file is touched), a speaker
# protection topology variant and the V/I feedback service. The kernel's speaker VOLUME
# CEILING STAYS IN PLACE: no modprobe options are set, so the patched drivers keep the limits.
#
# usage: sudo ./install.sh [ftm|test|production]     (default: ftm)
#   ftm        factory test mode: the DSP measures each coil's resistance (verification)
#   test       protection with lowered limits (35 C, 0.15 mm) to check that it reacts
#   production protection with the Zenbook's own Windows ACDB limits (90 C, 0.6 mm)
#
# Everything is checked before anything is changed. Undo: sudo ./uninstall.sh
set -eu

KVER=7.2.15-200.fc44.aarch64
HERE=$(cd "$(dirname "$0")" && pwd)
PREFIX=/usr/local/lib/zenbook-sp
STATE=/var/lib/zenbook-sp
MODDIR=/lib/modules/$KVER/updates/zenbook-sp
FWDIR=/lib/firmware/updates/qcom/x1e80100
FWNAME=X1E80100-ASUS-Zenbook-A14-sp-tplg.bin
SOFTDEP=/etc/modprobe.d/zenbook-sp-overlay.conf
INITRD=/boot/initramfs-$KVER.img
DT=/sys/firmware/devicetree/base
SWR=$DT/soc@0/soundwire@6b10000
VARIANT=${1:-ftm}

die() { echo "ERROR: $*" >&2; exit 1; }
hex1() { od -An -tx1 "$1" 2>/dev/null | tr -s ' \n' ' ' | sed 's/^ //;s/ $//'; }
hex4() { od -An -tx4 --endian=big "$1" 2>/dev/null | tr -s ' \n' ' ' | sed 's/^ //;s/ $//'; }

[ "$(id -u)" -eq 0 ] || die "run as root: sudo $0 $*"
[ "$(uname -r)" = "$KVER" ] || die "running kernel $(uname -r); this bundle was built for $KVER only"
case "$VARIANT" in ftm|test|production) ;; *) die "variant must be ftm, test or production" ;; esac
[ ! -e "$STATE/installed" ] || die "already installed; use select-variant.sh, or uninstall.sh first"

echo "== 1/4 verifying the bundle"
(cd "$HERE" && sha256sum -c --quiet SHA256SUMS) || die "bundle checksum mismatch"

echo "== 2/4 checking the live device tree against what the overlay was written for"
grep -qx 'asus,zenbook-a14-ux3407qa' "$DT/compatible" 2>/dev/null ||
	tr '\0' '\n' < "$DT/compatible" | grep -qx 'asus,zenbook-a14-ux3407qa' || die "not a Zenbook A14 UX3407QA"
[ ! -d "$DT/sound/wsa-vi-dai-link" ] || die "a WSA VI link already exists in the live tree"
for l in left_spkr right_spkr swr0 lpass_wsamacro q6apmbedai q6apm; do
	[ -e "$DT/__symbols__/$l" ] || die "label $l missing from the live tree"
done
[ "$(hex1 "$SWR/qcom,ports-block-pack-mode")" = "00 01 01 00 01 01 00 00 00 01 01 00 00" ] ||
	die "unexpected qcom,ports-block-pack-mode on soundwire@6b10000: $(hex1 "$SWR/qcom,ports-block-pack-mode")"
[ "$(hex4 "$SWR/speaker@0,0/#sound-dai-cells")" = "00000000" ] &&
	[ "$(hex4 "$SWR/speaker@0,1/#sound-dai-cells")" = "00000000" ] || die "unexpected speaker #sound-dai-cells"
ph() { hex4 "$DT$(tr -d '\0' < "$DT/__symbols__/$1")/phandle"; }
expect="$(ph left_spkr) $(ph right_spkr) $(ph swr0) 00000000 $(ph lpass_wsamacro) 00000000"
[ "$(hex4 "$DT/sound/wsa-dai-link/codec/sound-dai")" = "$expect" ] ||
	die "unexpected wsa-dai-link codec sound-dai: $(hex4 "$DT/sound/wsa-dai-link/codec/sound-dai")"
echo "   OK: stock values match the overlay's assumptions"

echo "== 3/4 checking the initramfs"
n_initrd=$(lsinitrd "$INITRD" 2>/dev/null |
	grep -cE 'snd-soc-wsa884x|snd-q6apm|q6apm-dai|snd-soc-x1e80100|soundwire-qcom' || true)
echo "   audio/SoundWire modules inside the initramfs: $n_initrd"

echo "== 4/4 installing (nothing was changed before this point)"
mkdir -p "$STATE/backup" "$PREFIX/tplg"

install -d "$MODDIR"
install -m644 "$HERE"/modules/*.ko "$MODDIR/"
depmod -a "$KVER"
for m in snd_soc_wsa884x snd_soc_x1e80100 snd_q6apm q6apm_dai zenbook_sp_overlay; do
	p=$(modinfo -k "$KVER" -n "$m")
	case "$p" in "$MODDIR"/*) echo "   module $m -> $p" ;; *) die "$m resolves to $p, not $MODDIR (run uninstall.sh)" ;; esac
done
install -m644 "$HERE/zenbook-sp-overlay.conf" "$SOFTDEP"
echo "   softdep: $SOFTDEP"

install -m644 "$HERE"/tplg/*.bin "$PREFIX/tplg/"
install -d "$FWDIR"
install -m644 "$PREFIX/tplg/$VARIANT.bin" "$FWDIR/$FWNAME"
echo "$VARIANT" > "$STATE/variant"
echo "   topology: $VARIANT -> $FWDIR/$FWNAME"

if [ "$n_initrd" -gt 0 ]; then
	cp -a "$INITRD" "$STATE/backup/"
	dracut -f --add-drivers zenbook_sp_overlay --kver "$KVER"
	touch "$STATE/initrd-rebuilt"
	echo "   initramfs rebuilt with the patched modules and the overlay module (original saved)"
fi

install -m755 "$HERE/spkr-vi-feedback.sh" /usr/local/lib/spkr-vi-feedback.sh
install -m644 "$HERE/spkr-vi-feedback.service" /etc/systemd/system/spkr-vi-feedback.service
install -m755 "$HERE/select-variant.sh" "$HERE/uninstall.sh" "$PREFIX/"
command -v restorecon >/dev/null 2>&1 && restorecon -R "$MODDIR" "$FWDIR" "$PREFIX" "$SOFTDEP" \
	/usr/local/lib/spkr-vi-feedback.sh /etc/systemd/system/spkr-vi-feedback.service || true
systemctl daemon-reload
systemctl enable spkr-vi-feedback.service
touch "$STATE/installed"

echo
echo "Installed (stage A, volume ceiling unchanged). Reboot to activate:  sudo systemctl reboot"
echo "Nothing in /boot was changed. To undo: sudo $PREFIX/uninstall.sh  (then reboot)"
