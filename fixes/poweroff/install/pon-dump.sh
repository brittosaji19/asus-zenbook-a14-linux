#!/bin/bash
# READ-ONLY: dump the PMK8550 PON registers that decide what a power-off does, and the recorded
# power-on / power-off reasons. Writes nothing to the PMIC. Run as root (debugfs).
#
#   sudo fixes/poweroff/install/pon-dump.sh          decoded registers
#   sudo fixes/poweroff/install/pon-dump.sh --save   also save both raw blocks (0x800-0x8ff,
#        0x1300-0x13ff) to /var/lib/zenbook-a14-pon/, and list what changed since the last
#        dump saved in an earlier boot (find where Gen3 records the power-on/off reasons)
#
# Readout 2026-12-02 12:3x (boot after the battery ran out, charger in): HLOS 0x5a/0x5b = 00/00,
# so on Gen3 the PS_HOLD reset type isn't at the old offsets. The Gen2 reason offsets read 0
# (PON_REASON1 can't really be 0), apart from 0x8c8 = 0x40 (UVLO under the Gen2 layout, which
# would fit the battery running out). So the Gen3 layout is still unknown.
# --save across a clean power-off (12:34, on battery): only 0x812 af->a7, 0x815/0x816 97->b7
# changed (PBS interrupt polarity/enable), and 0x8c8 stayed 0x40. The power-on/off reasons
# aren't in either PON block on this PMIC.
#
# Why (2026-12-02): every Shut Down restarts the laptop 18-21 s later, as fast as a reboot, with
# UEFI, with PSCI SYSTEM_OFF, and with the EC told about S5. At the end of a power-off the SoC
# drops PS_HOLD and the PMIC does what PON_PS_HOLD_RST_CTL says: 4 = shutdown, 1 = warm reset,
# 7 = hard reset. Linux's pm8941-pwrkey sets 4 before a power-off on older PMICs, but not on this
# Gen3 one (pon_gen3_pwrkey_data.supports_ps_hold_poff_config = false), so the value is whatever
# the firmware left. A reset type there would turn every power-off into a reboot.
set -u
[ "$(id -u)" -eq 0 ] || { echo "run as root: sudo $0" >&2; exit 1; }
mountpoint -q /sys/kernel/debug || mount -t debugfs none /sys/kernel/debug

# the regmap of PMIC SID 0 (pmic@0, the PMK8550 with pon@1300 = hlos, 0x800 = pbs)
rm=""
for d in /sys/kernel/debug/regmap/*; do
	[ "$(cat "$d/name" 2>/dev/null)" = "0-00" ] || [ "${d##*/}" = "0-00" ] && { rm=$d; break; }
done
if [ -z "$rm" ]; then
	echo "no regmap for SPMI 0-00; these exist:"
	for d in /sys/kernel/debug/regmap/*; do echo "  ${d##*/} (name: $(cat "$d/name" 2>/dev/null))"; done
	exit 1
fi
echo "regmap: $rm"

# one register; the registers file is "aaaa: vv" per line (9 bytes), one line per register
reg() {
	local line
	line=$(dd if="$rm/registers" bs=9 skip=$(($1)) count=1 2>/dev/null)
	case $line in
	"$(printf '%04x' $(($1))):"*) echo "${line#*: }" ;;
	*) grep -m1 "^$(printf '%04x' $(($1))):" "$rm/registers" | sed 's/^.*: //' ;;	# slow fallback
	esac
}
show() {	# ADDR NAME [DECODE]
	local v; v=$(reg "$1")
	printf '  0x%04x %-26s 0x%s %s\n' "$1" "$2" "$v" "${3:+$($3 "$v")}"
}
pstype() {
	case $((0x$1 & 0xf)) in
	1) echo "-> WARM RESET (a power-off becomes a reboot)" ;;
	4) echo "-> SHUTDOWN (a power-off stays off)" ;;
	7) echo "-> HARD RESET (a power-off becomes a reboot)" ;;
	*) echo "-> type $((0x$1 & 0xf))" ;;
	esac
}
psen() { [ $((0x$1 & 0x80)) -ne 0 ] && echo "-> PS_HOLD reset enabled" || echo "-> PS_HOLD reset disabled"; }
bits() {	# VALUE NAME7 ... NAME0
	local v=$((0x$1)) i=7 out=""; shift
	for n; do [ $((v >> i & 1)) -eq 1 ] && out="$out $n"; i=$((i - 1)); done
	echo "->${out:- none}"
}
onr() { bits "$1" KPDPWR CBLPWR PON1 USB_CHG DC_CHG RTC SMPL HARD_RESET; }

echo "PON_HLOS @ 0x1300 (type 0x01 = PON, subtype 0x09 = Gen3 HLOS):"
show 0x1304 TYPE
show 0x1305 SUBTYPE
show 0x1310 RT_STS
show 0x135a PS_HOLD_RST_CTL pstype
show 0x135b PS_HOLD_RST_CTL2 psen
echo "PON_PBS @ 0x800 (expect subtype 0x08 = Gen3 PBS). Reason registers: offsets as on Gen2 PON,"
echo "not confirmed for Gen3 (raw values are what count):"
show 0x0805 SUBTYPE
show 0x08c0 "PON_REASON1 (this boot)" onr
show 0x08c2 WARM_RESET_REASON1
show 0x08c4 ON_REASON
show 0x08c5 POFF_REASON1
show 0x08c7 OFF_REASON
show 0x08c8 FAULT_REASON1
show 0x08c9 FAULT_REASON2
show 0x08ca S3_RESET_REASON
echo "raw 0x08c0-0x08cf: $(for r in $(seq $((0x8c0)) $((0x8cf))); do printf '%s ' "$(reg "$r")"; done)"

[ "${1:-}" = "--save" ] || exit 0

block() {	# BASE: "aaaa vv" for the 256 registers of one peripheral
	local out
	out=$(dd if="$rm/registers" bs=9 skip=$(($1)) count=256 2>/dev/null)
	if [ "${out:0:4}" != "$(printf '%04x' $(($1)))" ]; then	# not one line per register: slow path
		out=$(grep -E "^$(printf '%02x' $(($1 >> 8)))[0-9a-f]{2}:" "$rm/registers")
	fi
	tr -d ':' <<< "$out"
}
dir=/var/lib/zenbook-a14-pon
mkdir -p "$dir"
boot=$(cat /proc/sys/kernel/random/boot_id)
f=$dir/$(date +%Y%m%d-%H%M%S)-${boot:0:8}.txt
{ block 0x800; block 0x1300; } > "$f"
echo
echo "saved: $f"
prev=$(ls "$dir"/*.txt 2>/dev/null | grep -v -- "-${boot:0:8}.txt" | sort | tail -n 1)
if [ -z "$prev" ]; then
	echo "no dump from an earlier boot yet: shut down, and after the restart run this again with --save"
	exit 0
fi
echo "changed since $(basename "$prev") (earlier boot):"
join "$prev" "$f" | awk '$2 != $3 {printf "  0x%s  %s -> %s\n", $1, $2, $3; n++} END {if (!n) print "  nothing"}'
echo "non-zero now:"
awk '$2 != "00" {printf "0x%s=%s ", $1, $2} END {print ""}' "$f" | fold -w 100 | sed 's/^/  /'
