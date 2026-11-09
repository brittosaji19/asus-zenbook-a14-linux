#!/usr/bin/env python3
"""Live, independent coil temperature monitor for the stage B thermal test.

usage: thermal_monitor.py capture.raw PLAY_PID [--abort-temp C] [--duration S]

Follows a growing raw V/I capture (S32_LE, 2 ch, 48 kHz; V bits 31..16, I bits 15..0). For every
1 s window and amplifier: coil resistance at the 16 Hz SP pilot (lock-in, ACDB sense factors)
-> temperature T = T0 + (R/R0 - 1) * 289 with the per-unit calibration, and the output level
(V rms, dB relative to the first steady windows). Kills PLAY_PID (aborts the test) if either
estimate exceeds --abort-temp or the V/I feedback has no data for 2 windows.
"""
import math
import os
import signal
import statistics
import struct
import sys
import time

RATE = 48000
WIN = RATE * 8                     # bytes per 1 s window (2 ch x 4 B)
VS = (22.0293, 21.9741)
IS = (3.8110, 3.7109)
R0 = (7.418, 7.590)                # per-unit calibration (pilot lock-in, cold)
T0 = (41.0, 40.0)
INV_ALPHA = 289.0


def lockin(x, f):
    m = sum(x) / len(x)
    w = 2 * math.pi * f / RATE
    re = im = 0.0
    for k, s in enumerate(x):
        v = s - m
        re += v * math.cos(w * k)
        im -= v * math.sin(w * k)
    return complex(re, im)


def analyse(chunk):
    w = struct.unpack("<%di" % (len(chunk) // 4), chunk)
    if all((s & 0xFFFFFFFF) in (0x80008000, 0) for s in w[:2000]):
        return None
    out = []
    for c in range(2):
        x = w[c::2]
        v = [s >> 16 for s in x]
        i = [((s & 0xFFFF) ^ 0x8000) - 0x8000 for s in x]
        iv, ii = lockin(v, 16.0), lockin(i, 16.0)
        ia_ma = abs(ii) * 2 / len(x) / 32768 * IS[c] * 1000
        r = (iv / ii).real * VS[c] / IS[c] if ia_ma > 0.8 else float("nan")
        mv = sum(v) / len(v)
        vrms = math.sqrt(sum((s - mv) ** 2 for s in v) / len(v)) / 32768 * VS[c]
        t = T0[c] + (r / R0[c] - 1) * INV_ALPHA if r == r else float("nan")
        out.append((r, t, vrms, ia_ma))
    return out


def main():
    path, pid = sys.argv[1], int(sys.argv[2])
    abort_t = float(sys.argv[sys.argv.index("--abort-temp") + 1]) if "--abort-temp" in sys.argv else 70.0
    duration = float(sys.argv[sys.argv.index("--duration") + 1]) if "--duration" in sys.argv else 80.0
    start, pos, n, nodata, ref = time.time(), 0, 0, 0, [None, None]
    hist = []
    print(f"  t  |  left: R ohm   T C   V rms  dB    |  right: R ohm   T C   V rms  dB    (abort at {abort_t:.0f} C)")
    last_growth = time.time()
    while time.time() - start < duration:
        try:
            size = os.path.getsize(path)
        except OSError:
            size = 0
        if size - pos < WIN:
            if time.time() - last_growth > 3 and n > 0:
                break
            time.sleep(0.2)
            continue
        last_growth = time.time()
        with open(path, "rb") as f:
            f.seek(pos)
            chunk = f.read(WIN)
        pos += WIN
        n += 1
        res = analyse(chunk)
        if res is None:
            nodata += 1
            print(f"{n:4d} | NO V/I DATA")
            if nodata >= 2:
                os.kill(pid, signal.SIGTERM)
                print("ABORT: V/I feedback lost")
                break
            continue
        nodata = 0
        cols = []
        for c, (r, t, vrms, _) in enumerate(res):
            db = 20 * math.log10(vrms) if vrms > 0 else -99
            if n == 3:
                ref[c] = db
            d = db - ref[c] if ref[c] is not None else 0.0
            cols.append(f"{r:6.3f} {t:6.1f} {vrms:6.2f} {d:+5.1f}")
        hist.append((n, res, [(20 * math.log10(x[2]) - ref[c]) if ref[c] is not None and x[2] > 0 else 0.0
                             for c, x in enumerate(res)]))
        print(f"{n:4d} | {cols[0]}  |  {cols[1]}", flush=True)
        if any(t == t and t > abort_t for _, t, _, _ in res):
            os.kill(pid, signal.SIGTERM)
            print(f"ABORT: coil estimate above {abort_t:.0f} C")
            break
    print("\nsummary:")
    for c, name in ((0, "left "), (1, "right")):
        ts = [h[1][c][1] for h in hist if h[1][c][1] == h[1][c][1]]
        if not ts:
            print(f"  {name}: no pilot data")
            continue
        first_att = next(((h[0], h[1][c][1], h[2][c]) for h in hist if h[0] > 3 and h[2][c] <= -1.0), None)
        last = hist[-1]
        print(f"  {name}: start {ts[0]:.1f} C, max {max(ts):.1f} C, end {last[1][c][1]:.1f} C; level change at end "
              f"{last[2][c]:+.1f} dB; " + (f"protection started attenuating (>=1 dB) at t={first_att[0]} s, "
              f"T={first_att[1]:.1f} C" if first_att else "no attenuation >= 1 dB"))


if __name__ == "__main__":
    main()
