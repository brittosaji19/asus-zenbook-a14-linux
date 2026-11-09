#!/bin/sh
# Switch the speaker protection topology variant (takes effect after a reboot).
# usage: sudo select-variant.sh off|ftm|test|production
#   off: no protection topology; the patched drivers fall back to the stock topology
#        and keep the volume ceiling (same behaviour as stock Fedora).
set -eu
PREFIX=/usr/local/lib/zenbook-sp
STATE=/var/lib/zenbook-sp
FWDIR=/lib/firmware/updates/qcom/x1e80100
FWNAME=X1E80100-ASUS-Zenbook-A14-sp-tplg.bin
die() { echo "ERROR: $*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || die "run as root"
[ -e "$STATE/installed" ] || die "not installed"
v=${1:-}
case "$v" in
off) rm -f "$FWDIR/$FWNAME" ;;
ftm|test|production) install -m644 "$PREFIX/tplg/$v.bin" "$FWDIR/$FWNAME" ;;
*) die "usage: $0 off|ftm|test|production" ;;
esac
echo "$v" > "$STATE/variant"
command -v restorecon >/dev/null 2>&1 && restorecon -R "$FWDIR" || true
echo "topology variant: $v (reboot to activate)"
