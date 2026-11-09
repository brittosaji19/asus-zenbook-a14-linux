#!/usr/bin/env python3
"""Independent check of the WSA884x V/I feedback on the Zenbook A14.

Reads the 50 ms V/I probe that spkr-vi-feedback writes every second (/run/spkr-vi-probe.raw:
S32_LE, 2 ch = left/right amp, V in bits 31..16, I in bits 15..0) and computes each coil's
resistance in ohms with the Zenbook ACDB's sense scale factors (SP_TH_VI_DYNAMIC_CFG):
    R = (sum v*i / sum i*i) * vsen_2_v / isen_2_a
then a rough coil temperature from the ACDB R0/T0 and resistivity coefficient (1/289 per K).
The DSP's own estimate is what protects the speakers; this is only a cross-check.

usage: vi_check.py [seconds]        (needs something playing on the speakers)
"""
import math
import os
import struct
import sys
import time

PROBE = "/run/spkr-vi-probe.raw"
VSEN_2_V = (22.0293, 21.9741)     # V per full scale, left/right (ACDB)
ISEN_2_A = (3.8110, 3.7109)       # A per full scale, left/right (ACDB)
R0 = (8.016, 7.981)               # Ohm at T0 (ACDB r0_safe)
T0 = 25.0
INV_ALPHA = 289.0                 # ACDB resistivity_coeff_inv_alpha
T_TARGET = 90.0                   # ACDB thermal target


def analyse(d):
    n = len(d) // 8
    if n == 0:
        return None
    w = struct.unpack("<%di" % (2 * n), d[:8 * n])
    if all((s & 0xFFFFFFFF) in (0x80008000, 0) for s in w):
        return "nodata"
    out = []
    for c in range(2):
        x = w[c::2]
        v = [s >> 16 for s in x]
        i = [((s & 0xFFFF) ^ 0x8000) - 0x8000 for s in x]
        mv, mi = sum(v) / n, sum(i) / n
        v = [a - mv for a in v]
        i = [b - mi for b in i]
        vi = sum(a * b for a, b in zip(v, i))
        ii = sum(b * b for b in i)
        vv = sum(a * a for a in v)
        vrms = math.sqrt(vv / n) / 32768 * VSEN_2_V[c]
        corr = vi / math.sqrt(ii * vv) if ii and vv else 0.0
        r = (vi / ii) * VSEN_2_V[c] / ISEN_2_A[c] if ii else float("nan")
        out.append((r, vrms, corr))
    return out


def main():
    secs = float(sys.argv[1]) if len(sys.argv) > 1 else 10
    end = time.time() + secs
    last = None
    print("time      | left: R ohm  ~T C   Vrms  corr | right: R ohm  ~T C   Vrms  corr")
    while time.time() < end:
        try:
            st = os.stat(PROBE)
            d = open(PROBE, "rb").read()
        except OSError:
            print("no probe file (service not running or speakers idle)")
            time.sleep(1)
            continue
        if st.st_mtime == last:
            time.sleep(0.2)
            continue
        last = st.st_mtime
        res = analyse(d)
        if res == "nodata":
            print(time.strftime("%H:%M:%S"), "| NO V/I DATA (all samples 0x80008000/0)")
        elif res:
            cols = []
            for c, (r, vrms, corr) in enumerate(res):
                if vrms < 0.05 or corr < 0.9:
                    cols.append(f"   quiet/noisy        {vrms:5.2f} {corr:5.2f}")
                else:
                    t = T0 + (r / R0[c] - 1) * INV_ALPHA
                    cols.append(f"   {r:6.3f}  {t:5.0f}{' HOT' if t > T_TARGET - 10 else '    '} {vrms:5.2f} {corr:5.2f}")
            print(time.strftime("%H:%M:%S"), "|", cols[0], "|", cols[1])
        time.sleep(0.2)


if __name__ == "__main__":
    main()
