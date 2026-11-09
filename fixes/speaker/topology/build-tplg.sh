#!/bin/sh
# Build a Zenbook A14 speaker protection topology.
#   topology/build-tplg.sh <out.bin> [zenbook_sp_blob.py options: --r0 L,R --t0 L,R --temp-tgt C --xmax MM --ftm]
# Inputs: third_party/audioreach-topology (linux-msm, d6bb205), sp-templates/ (x1e-speakers SP m4),
# X1E80100-ASUS-Zenbook-A14-SP.m4, ../acdb/sp_params.json (Zenbook Windows ACDB).
set -eu
top=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$1"); shift
ar="$top/third_party/audioreach-topology"
[ "$(git -C "$ar" rev-parse --short HEAD)" = d6bb205 ] || { echo "audioreach-topology not at d6bb205" >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp -r "$ar/." "$tmp/"
cp -r "$top/sp-templates" "$tmp/sp"
python3 -I "$top/../scripts/zenbook_sp_blob.py" "$top/../acdb/sp_params.json" 0x6053 0x61a3 "$@" > "$tmp/sp/sp_cfg.m4"
(cd "$tmp" && m4 -I . "$top/X1E80100-ASUS-Zenbook-A14-SP.m4" > tplg.conf)
alsatplg -c "$tmp/tplg.conf" -o "$out" 2>&1 | grep -v "undefined s" || true
ls -l "$out"
