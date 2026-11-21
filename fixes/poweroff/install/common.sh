# shared by the poweroff-*.sh scripts (sourced, not run)
KVER=$(uname -r)
KO=$(cd "$(dirname "$0")/.." && pwd)/kernels/$KVER/zenbook_psci_poweroff.ko
MOD=zenbook_psci_poweroff
MODDIR=/lib/modules/$KVER/updates/zenbook-poweroff
CONF=/etc/modules-load.d/zenbook-poweroff.conf
[ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }
install_module() {
	[ -f "$KO" ] || { echo "not built for $KVER: zenbook-a14 rebuild $KVER poweroff" >&2; exit 1; }
	[ "$(modinfo -F vermagic "$KO" | cut -d' ' -f1)" = "$KVER" ] || { echo "$KO is not built for $KVER" >&2; exit 1; }
	rm -f "$MODDIR/zenbook_efi_poweroff.ko"	# leftover from the first (wrong) attempt
	install -d "$MODDIR"
	install -m644 "$KO" "$MODDIR/"
	command -v restorecon >/dev/null 2>&1 && restorecon -R "$MODDIR"
	depmod -a "$KVER"
	modprobe "$MOD"
	if dmesg | grep -q "$MOD: power-off now uses PSCI SYSTEM_OFF directly"; then
		echo "OK: module loaded, power-off now skips UEFI and uses PSCI SYSTEM_OFF"
	else
		echo "ERROR: module did not report success:"; dmesg | grep "$MOD" | tail -3; exit 1
	fi
}
