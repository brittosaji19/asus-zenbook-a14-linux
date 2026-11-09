#!/usr/bin/env python3
"""Lock-in impedance analysis of a raw WSA884x V/I feedback capture (Zenbook A14).

usage: vi_lockin.py capture.raw        (S32_LE, 2 ch = left/right amp, 48 kHz;
                                         each word: V in bits 31..16, I in bits 15..0)

For every 1 s window and each test frequency (16 Hz SP pilot, 100 Hz, 1 kHz) it computes the
complex V and I amplitudes at that frequency and Z = V/I, scaled to ohms with the Zenbook ACDB
sense factors (vsen_2_v / isen_2_a). Below the ~500 Hz resonance (16 / 100 Hz) Re{Z} is close
to the coil's DC resistance; at 1 kHz it is higher (voice coil inductance, motional losses).
"""
import cmath
import math
import statistics
import struct
import sys

RATE = 48000
VSEN_2_V = (22.0293, 21.9741)
ISEN_2_A = (3.8110, 3.7109)
R0_ACDB = (8.016, 7.981)
FREQS = (16.0, 100.0, 1000.0)


def load(path):
    d = open(path, "rb").read()
    n = len(d) // 8
    w = struct.unpack("<%di" % (2 * n), d[:8 * n])
    chans = []
    for c in range(2):
        x = w[c::2]
        v = [s >> 16 for s in x]
        i = [((s & 0xFFFF) ^ 0x8000) - 0x8000 for s in x]
        chans.append((v, i))
    nodata = all((s & 0xFFFFFFFF) in (0x80008000, 0) for s in w[: 2 * min(n, 48000)])
    return chans, n, nodata


def phasor(x, f, start, length):
    seg = x[start:start + length]
    m = sum(seg) / length
    w = -2j * math.pi * f / RATE
    acc = 0j
    for k, s in enumerate(seg):
        acc += (s - m) * cmath.exp(w * k)
    return 2 * acc / length       # complex amplitude in counts


def main():
    chans, n, nodata = load(sys.argv[1])
    print(f"capture: {n / RATE:.1f} s{'  ** NO V/I DATA **' if nodata else ''}")
    if nodata:
        return 1
    win = RATE
    results = {(c, f): [] for c in range(2) for f in FREQS}
    print("  t  | ch    f      Re{Z} ohm  Im{Z} ohm   |I| mA   |V| mV")
    for start in range(0, n - win + 1, win):
        for c in range(2):
            v, i = chans[c]
            k = VSEN_2_V[c] / ISEN_2_A[c]
            best = None
            for f in FREQS:
                iv, ii = phasor(v, f, start, win), phasor(i, f, start, win)
                ia_ma = abs(ii) / 32768 * ISEN_2_A[c] * 1000
                va_mv = abs(iv) / 32768 * VSEN_2_V[c] * 1000
                if best is None or ia_ma > best[2]:
                    best = (f, iv / ii if abs(ii) > 0 else 0j, ia_ma, va_mv)
            f, z, ia, va = best
            z *= k
            if ia > 0.5:           # >0.5 mA at that frequency: usable
                results[(c, f)].append(z.real)
            print(f"{start / RATE:4.0f} | {'L' if c == 0 else 'R'} {f:6.0f}   {z.real:9.3f}  {z.imag:9.3f}  {ia:7.2f}  {va:7.1f}")
    print("\nsummary (median Re{Z} of windows where that frequency dominates):")
    for c in range(2):
        parts = []
        for f in FREQS:
            r = results[(c, f)]
            parts.append(f"{f:.0f} Hz: " + (f"{statistics.median(r):.3f} ohm (n={len(r)})" if r else "-"))
        print(f"  {'left ' if c == 0 else 'right'} (ACDB R0 {R0_ACDB[c]:.3f}):  " + " | ".join(parts))
    return 0


if __name__ == "__main__":
    sys.exit(main())
