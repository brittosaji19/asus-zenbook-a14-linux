#!/usr/bin/env python3
"""Read-only extractor for speaker-protection calibration in a Qualcomm AudioReach ACDB.

Usage: acdb_sp_extract.py <acdb_cal.acdb> <out.json> [--all]

ACDB layout (AudioReach graphservices acdb): 'ACDB' magic, then from offset 12 a
sequence of chunks <tag:4><size:u32><payload>. Relevant chunks:
  SGIT  subgraph -> [proc -> (module id, instance id)] map
  CSLU  per-subgraph calibration key vectors -> CAKT (keys) + CDLU (value LUT)
  CDLU  key values -> CDDE (iid,pid pairs) + CDDO (pool offsets)
  POOL  <size:u32><payload> blobs
"""
import json
import struct
import sys

SP_MODULES = {
    0x070010E2: "SPEAKER_PROTECTION (RX, SPv5)",
    0x070010E3: "SPEAKER_PROTECTION_VI (SPv5)",
    0x070010E4: "SP related (unknown)",
    0x0701000F: "SPEAKER_PROTECTION_V7 (RX)",
    0x0702C003: "SPEAKER_PROTECTION_V7_VI",
    0x07001180: "CPS_DATA_ROUTER_V7",
    0x070010E5: "HAPTICS_VI",
}


def u32(d, o):
    return struct.unpack_from("<I", d, o)[0]


def u32s(d, o, n):
    return list(struct.unpack_from(f"<{n}I", d, o))


def main():
    path, out_path = sys.argv[1], sys.argv[2]
    dump_all = "--all" in sys.argv[3:]
    with open(path, "rb") as f:
        d = f.read()
    if d[:4] != b"ACDB":
        sys.exit("not an ACDB file")

    chunks = {}
    off = 12
    while off + 8 <= len(d):
        tag = d[off:off + 4].decode("latin1")
        size = u32(d, off + 4)
        chunks[tag] = (off + 8, size)
        off += 8 + size
    print("# chunks:", " ".join(sorted(chunks)))

    # subgraph -> modules
    base, _ = chunks["SGIT"]
    o = base
    nsg = u32(d, o); o += 4
    sg_mods = {}
    for _ in range(nsg):
        sg, _nproc, sz = u32s(d, o, 3); o += 12
        end, p, mods = o + sz, o, []
        while p < end:
            proc, cnt = u32s(d, p, 2); p += 8
            for _ in range(cnt):
                mid, iid = u32s(d, p, 2); p += 8
                mods.append((proc, mid, iid))
        sg_mods[sg] = mods
        o = end

    iid2mid = {iid: mid for mods in sg_mods.values() for _, mid, iid in mods}
    print(f"# {len(sg_mods)} subgraphs")
    for sg, mods in sorted(sg_mods.items()):
        if dump_all or any(mid in SP_MODULES for _, mid, _ in mods):
            print(f"SG {sg:#010x}:")
            for proc, mid, iid in mods:
                print(f"   proc={proc} mid={mid:#010x} iid={iid:#06x} {SP_MODULES.get(mid, '')}")

    sp_iids = {iid for iid, mid in iid2mid.items() if mid in SP_MODULES}
    pool_base, _ = chunks["POOL"]
    cslu, _ = chunks["CSLU"]
    cakt, _ = chunks["CAKT"]
    cdlu, _ = chunks["CDLU"]
    cdde, _ = chunks["CDDE"]
    cddo, _ = chunks["CDDO"]

    out = []
    print("\n# calibration for SP modules")
    o = cslu
    nsg = u32(d, o); o += 4
    for _ in range(nsg):
        sg, nckv = u32s(d, o, 2); o += 8
        for _ in range(nckv):
            off_key, off_lut = u32s(d, o, 2); o += 8
            k = cakt + off_key
            nkeys = u32(d, k)
            keys = u32s(d, k + 4, nkeys)
            lp = cdlu + off_lut
            _lut_nkeys, nent = u32s(d, lp, 2); lp += 8
            for _ in range(nent):
                vals = u32s(d, lp, nkeys); lp += 4 * nkeys
                off_def, off_dot, _off_dot2 = u32s(d, lp, 3); lp += 12
                de = cdde + off_def
                npairs = u32(d, de); de += 4
                do = cddo + off_dot + 4
                for _ in range(npairs):
                    iid, pid = u32s(d, de, 2); de += 8
                    poff = u32(d, do); do += 4
                    if not dump_all and iid not in sp_iids:
                        continue
                    psize = u32(d, pool_base + poff)
                    payload = d[pool_base + poff + 4: pool_base + poff + 4 + psize]
                    mid = iid2mid.get(iid, 0)
                    ckv = ",".join(f"{a:#x}={b:#x}" for a, b in zip(keys, vals))
                    print(f"SG {sg:#010x} CKV[{ckv}] iid={iid:#06x} mid={mid:#010x} pid={pid:#010x} len={len(payload)}")
                    out.append({"sg": sg, "ckv": {str(a): b for a, b in zip(keys, vals)},
                                "iid": iid, "mid": mid, "pid": pid, "data": payload.hex()})
    with open(out_path, "w") as f:
        json.dump(out, f, indent=1)
    print(f"\n# wrote {len(out)} entries to {out_path}")


if __name__ == "__main__":
    main()
