#!/usr/bin/env python3
"""Build AudioReach topology module-config blobs for the speaker protection RX / VI modules
of the ASUS Zenbook A14 from ITS OWN Windows ACDB values (sp_params.json from acdb_sp_extract.py).

usage: zenbook_sp_blob.py sp_params.json RX_IID VI_IID [--r0 L,R --t0 L,R] [--temp-tgt C] [--xmax MM] [--ftm]
                         > sp_cfg.m4
  --r0/--t0: per-unit calibration (coil resistance in Ohm measured cold on THIS laptop, and the
             reference temperature in C), replacing the ACDB r0_safe/t0_safe.

Same blob format as x1e-speakers' sp_blob.py (header {size incl. header, 0x01001006, 0, 0}, then
APM_CMD_SET_CFG params {iid, pid, size, 0} + payload padded to 8 bytes), but:
  * R0/T0 come from this ACDB's SP_TH_VI_DYNAMIC_CFG (r0_safe / t0_safe), NOT the Vivobook's
    hard-coded 7.345 / 7.567 Ohm.
  * --temp-tgt / --xmax verify the ACDB's own values (Zenbook: 90 C, 0.6 mm) before patching.
Linux graph adjustments (as in x1e-speakers): RX input is 16 bit, VI runs at 48 kHz.
"""
import json
import struct
import sys

MODULE_CFG_TYPE = 0x01001006
WIN_RX_IID, WIN_VI_IID = 0x411A, 0x4121
SKIP = {
    0x08001026,  # PARAM_ID_MODULE_ENABLE (kernel sends it)
    0x08001203,  # PARAM_ID_SP_VI_CHANNEL_MAP_CFG (kernel sends it)
    0x080010A6,  # unknown generic param present in every module
}
SP_STATIC_CFG = 0x080011E8        # RX: sampling_rate, bits_per_sample, ...
SP_VI_STATIC_CFG = 0x080011F6     # VI: num_speakers, sampling_rate, fpilot, ...
SP_DYNAMIC_CFG = 0x08001532       # RX dynamic cfg
TH_VI_DYNAMIC_CFG = 0x08001535    # VI: per-ch r0_safe (q24), ..., t0_safe (q6)
SP_TH_VI_R0T0_CFG = 0x080011F5    # VI: num_ch, {r0_cali_q24, t0_cali_q6, reserved}[n]
SP_OP_MODE_V5 = 0x080011E9
SP_VI_OP_MODE_CFG = 0x080011F4
SP_TH_VI_FTM_CFG = 0x080011F9
OP_MODE_FTM = 2

# RX dynamic cfg layout: 120 B notch filter + 41 x i32 header -> th_ctrl[ch] (40 B each) at 284;
# temp_tgt_q6 is field 7 of th_ctrl; ex_ctrl[ch] (312 B each) at 364, max_excursion_mm_q27 field 3.
NUM_CH_OFF = 120 + 40 * 4
TH_BASE, TH_SIZE, TEMP_TGT_FIELD = 284, 40, 7
EX_BASE, EX_SIZE, XMAX_FIELD = 364, 312, 3


def arg(name):
    return float(sys.argv[sys.argv.index(name) + 1]) if name in sys.argv else None


def patch(pid, data):
    b = bytearray(data)
    if pid == SP_DYNAMIC_CFG:
        assert len(b) == 988, len(b)
        n = struct.unpack_from('<i', b, NUM_CH_OFF)[0]
        assert n == 2, n
        tgt, xmax = arg('--temp-tgt'), arg('--xmax')
        for ch in range(n):
            to = TH_BASE + ch * TH_SIZE + 4 * TEMP_TGT_FIELD
            xo = EX_BASE + ch * EX_SIZE + 4 * XMAX_FIELD
            cur_t = struct.unpack_from('<i', b, to)[0] / 64
            cur_x = struct.unpack_from('<i', b, xo)[0] / 2**27
            assert 60 <= cur_t <= 100, f'unexpected temp_tgt {cur_t} at {to}'
            assert 0.1 <= cur_x <= 1.0, f'unexpected xmax {cur_x} at {xo}'
            if tgt is not None:
                assert tgt <= cur_t, 'test builds may only LOWER the thermal target'
                struct.pack_into('<i', b, to, round(tgt * 64))
            if xmax is not None:
                assert xmax <= cur_x, 'test builds may only LOWER Xmax'
                struct.pack_into('<i', b, xo, round(xmax * 2**27))
            sys.stderr.write(f'ch{ch}: temp_tgt {cur_t} -> {tgt if tgt is not None else cur_t} C, '
                             f'xmax {cur_x:.3f} -> {xmax if xmax is not None else round(cur_x, 3)} mm\n')
    elif pid == SP_STATIC_CFG:
        assert struct.unpack_from('<I', b, 0)[0] == 48000
        struct.pack_into('<I', b, 4, 16)            # Linux playback graph feeds S16
    elif pid == SP_VI_STATIC_CFG:
        assert struct.unpack_from('<I', b, 0)[0] == 2
        struct.pack_into('<I', b, 4, 48000)         # VI stream runs at 48 kHz on Linux
    return bytes(b)


def r0t0_from_acdb(data):
    n = struct.unpack_from('<I', data, 0)[0]
    vals = []
    for ch in range(n):
        f = struct.unpack_from('<iIihhhHHhHHHh', data, 4 + 32 * ch)
        r0, t0 = f[0] / 2**24, f[8] / 64
        assert 4.0 < r0 < 12.0 and 15.0 <= t0 <= 35.0, (r0, t0)
        vals.append((r0, t0))
    return vals


def blob(params, iid):
    body = b''
    for pid, data in params:
        body += struct.pack('<IIII', iid, pid, len(data), 0) + data
        body += b'\0' * (-len(data) % 8)
    return struct.pack('<IIII', 16 + len(body), MODULE_CFG_TYPE, 0, 0) + body


def m4_bytes(name, b):
    return "define(`%s', `%s') dnl\n" % (name, ','.join('0x%02x' % x for x in b))


def main():
    entries = json.load(open(sys.argv[1]))
    rx_iid, vi_iid = int(sys.argv[2], 0), int(sys.argv[3], 0)
    out = {WIN_RX_IID: [], WIN_VI_IID: []}
    r0t0 = None
    for e in entries:
        data = bytes.fromhex(e['data'])
        if e['iid'] == WIN_VI_IID and e['pid'] == TH_VI_DYNAMIC_CFG:
            r0t0 = r0t0_from_acdb(data)
        if e['iid'] in out and e['pid'] not in SKIP:
            out[e['iid']].append((e['pid'], patch(e['pid'], data)))
    assert r0t0, 'TH_VI_DYNAMIC_CFG missing'
    if '--r0' in sys.argv or '--t0' in sys.argv:
        r0s = [float(x) for x in sys.argv[sys.argv.index('--r0') + 1].split(',')]
        t0s = [float(x) for x in sys.argv[sys.argv.index('--t0') + 1].split(',')]
        assert len(r0s) == len(t0s) == len(r0t0), 'need --r0 L,R and --t0 L,R'
        for (acdb_r0, _), r0, t0 in zip(r0t0, r0s, t0s):
            assert abs(r0 / acdb_r0 - 1) <= 0.10, f'R0 {r0} more than 10% from the ACDB value {acdb_r0}'
            assert 15.0 <= t0 <= 60.0, f'T0 {t0} out of range'
        sys.stderr.write('ACDB r0_safe (NOT used): ' + ', '.join(f'{r:.3f} Ohm @ {t} C' for r, t in r0t0) + '\n')
        r0t0 = list(zip(r0s, t0s))
        sys.stderr.write('per-unit calibration used: ' + ', '.join(f'{r:.3f} Ohm @ {t} C' for r, t in r0t0) + '\n')
    sys.stderr.write('R0/T0 in the blob: ' + ', '.join(f'{r:.3f} Ohm @ {t} C' for r, t in r0t0) + '\n')
    out[WIN_VI_IID].append((SP_TH_VI_R0T0_CFG, struct.pack(
        '<I' + 'ihh' * len(r0t0), len(r0t0),
        *[v for r0, t0 in r0t0 for v in (round(r0 * 2**24), round(t0 * 64), 0)])))
    if '--ftm' in sys.argv:
        out[WIN_RX_IID].append((SP_OP_MODE_V5, struct.pack('<I', OP_MODE_FTM)))
        out[WIN_VI_IID] += [(SP_VI_OP_MODE_CFG, struct.pack('<5I', 2, OP_MODE_FTM, 0, 0, 0)),
                            (SP_TH_VI_FTM_CFG, struct.pack('<5I', 2, 1000, 2000, 1000, 2000))]
    rx, vi = blob(out[WIN_RX_IID], rx_iid), blob(out[WIN_VI_IID], vi_iid)
    sys.stdout.write('dnl generated by zenbook_sp_blob.py from the Zenbook A14 Windows ACDB, do not edit\n')
    sys.stdout.write(m4_bytes('SP_RX_CFG_BYTES', rx))
    sys.stdout.write(m4_bytes('SP_VI_CFG_BYTES', vi))
    sys.stderr.write('RX %d params %d bytes, VI %d params %d bytes\n'
                     % (len(out[WIN_RX_IID]), len(rx), len(out[WIN_VI_IID]), len(vi)))


if __name__ == '__main__':
    main()
