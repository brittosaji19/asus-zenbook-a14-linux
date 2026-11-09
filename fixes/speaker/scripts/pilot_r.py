#!/usr/bin/env python3
"""R at the 16 Hz SP pilot tone from a raw V/I capture: pilot_r.py capture.raw [from_s] [to_s]"""
import math, statistics, struct, sys
RATE = 48000; VS = (22.0293, 21.9741); IS = (3.8110, 3.7109)
def lockin(x, f, s, L):
    m = sum(x[s:s + L]) / L; re = im = 0.0; w = 2 * math.pi * f / RATE
    for k in range(L):
        v = x[s + k] - m; re += v * math.cos(w * k); im -= v * math.sin(w * k)
    return complex(re, im)
d = open(sys.argv[1], 'rb').read(); n = len(d) // 8
a = int(sys.argv[2]) if len(sys.argv) > 2 else 1; b = int(sys.argv[3]) if len(sys.argv) > 3 else n // RATE - 1
w = struct.unpack('<%di' % (2 * n), d[:8 * n])
out = []
for c in range(2):
    x = w[c::2]; v = [q >> 16 for q in x]; i = [((q & 0xffff) ^ 0x8000) - 0x8000 for q in x]
    rs = []
    for t in range(a, min(b, n // RATE)):
        iv, ii = lockin(v, 16, t * RATE, RATE), lockin(i, 16, t * RATE, RATE)
        if abs(ii) * 2 / RATE / 32768 * IS[c] * 1000 > 0.8:
            rs.append((iv / ii).real * VS[c] / IS[c])
    out.append(f"{'L' if c == 0 else 'R'}: " + (f"{statistics.mean(rs):.3f} ohm (n={len(rs)})" if rs else "no pilot"))
print("   lock-in R @ 16 Hz pilot   " + "  |  ".join(out))
