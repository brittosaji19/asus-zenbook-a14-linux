# Zenbook A14: external 4K monitor capped at 60 Hz (Windows runs it at 120 Hz)

## Symptom
An AORUS FO32U2P (3840x2160, up to 240 Hz) on USB-C (`DP-2`) is offered 4K only up to 60 Hz in
KDE. 2560x1440@240 and 1920x1080@240 are offered. Windows runs the same monitor at 4K@120.
Found 2026-12-08 on 7.3.6-300.fc45, KWin 6.8.3.

## Root cause (source: v7.3.6)
The msm driver drops every 4K mode above 60 Hz that the monitor's EDID lists. Two checks do it,
and both depend only on the mode's pixel clock:

- **Display engine (DPU)**, `dpu_crtc_mode_valid()`: pixel clock x 1.05
  (`clk_inefficiency_factor` for x1e80100) / 2 (two layer mixers, 3D merge) must not exceed the
  MDP core clock. That clock's top OPP is 575 MHz (live DT), so the pixel clock must be at most
  **1095 MHz**.
- **DP link**, `msm_dp_display_mode_valid()`: pixel clock x bpp must fit in lanes x rate x 8.
  HBR3 x 4 lanes = 25.92 Gbps, so at 8 bpc the pixel clock must be at most **1080 MHz**. The
  driver lowers bpp in steps of 6 to make a mode fit (30 -> 24 -> 18).
  The 675 MHz pixel-clock cap is not the limit here: with wide bus it applies to half the clock.

What the EDID offers above 4K@60 doesn't fit:

| EDID mode | pixel clock | DPU needs (max 575) |
|---|---|---|
| CTA VIC 117/118, 4K@100/120 | 1188 MHz | 624 MHz |
| DisplayID 4K@165 / 200 / 240 | 1543 / 1903 / 2291 MHz | 810+ MHz |
| DisplayID 2560x1440@240 (kept) | 1056.75 MHz | 555 MHz |

msm has no DSC on DP, so these modes can't be compressed to fit. Windows probably uses DSC (not
checked).

KWin's own custom modes (`kscreen-doctor output.X.addCustomMode...reduced`) don't help. They
come from libxcvt's CVT reduced blanking v1: 4K@120 = 1097.25 MHz, which needs 576.1 MHz of
DPU clock and 26.3 Gbps, just over both limits.

## Fix: a 4K@120 custom mode with tighter blanking
Use the monitor's own 4K@60 timing (its first EDID detailed timing,
`3840 3888 3920 4000 / 2160 2163 2168 2222 +hsync -vsync`, 533.25 MHz) at twice the clock:
**1066.56 MHz = 120.000 Hz**. That needs 560 MHz of DPU clock and 25.6 Gbps at 8 bpc, so both
checks pass. Only the vertical blanking gets shorter (62 lines: 465 µs -> 232 µs), and this
monitor accepts it.

KWin 6.8 can hold a custom mode with exact timings (`kde_mode_list_v2.add_cvt`), but nothing in
Plasma exposes that. `kwin-modeline.py` speaks the protocol directly (stdlib Python, run as
your user inside the Plasma session):

```
./kwin-modeline.py add DP-2 1066560 3840 3888 3920 4000 2160 2163 2168 2222 +hsync -vsync
./kwin-modeline.py list DP-2          # the new mode is tagged [custom]; note its index
./kwin-modeline.py try DP-2 47 20     # 20 s at that mode, then back (watch the monitor)
./kwin-modeline.py set DP-2 47        # keep it (or pick 120 Hz in System Settings > Display)
```

KWin keeps the mode itself, per monitor (EDID identifier), in `~/.config/kwinoutputconfig.json`
(`customModes`). Other monitors don't see it. No root and no kernel change, so this isn't part
of the `zenbook-a14` CLI.

Undo: pick another mode, then `./kwin-modeline.py remove DP-2 <index>`.

`dp-link-info.sh` (read-only, needs root) prints the DP link state from debugfs: rate, lanes,
bpp, the timing in use, and the MDP core clock.

## Status
| check | result |
|---|---|
| 4K@120, 20 s test (2026-12-08 16:40) | **works**: picture, monitor OSD reports 120 Hz, no kernel messages |
| set as the mode (2026-12-08), `dp-link-info.sh` | DP-2: rate 810000 (HBR3), 4 lanes, 1066560 kHz, 120 Hz, **bpp 24**; MDP core clock 575000000 |
| survives re-login / reboot / re-plug | ? |
| suspend / resume at 120 Hz | ? |
| power draw vs 60 Hz | ? (the MDP clock runs at its top step at 120 Hz; not compared with 60 Hz) |
| CVT-RB2 4K@120 (1075.785 MHz, `3840 3848 3880 3920 / 2160 2273 2281 2287`) | passes both checks on paper; not tested on the monitor, removed |

## Limits
- **8 bpc at 120 Hz.** 10 bpc doesn't fit the link. At 4K@60 (594 MHz) the driver's rule gives
  10 bpc. That is worked out from the source, not measured.
- **About 124 Hz is the ceiling at 4K** without DSC: 1080 MHz / (3920 x 2222) even with the
  tightest blanking. 144 Hz and above can't be done this way.
- **It needs the 4-lane link.** `dp-link-info.sh` shows 4 lanes, and the monitor's USB hub
  enumerates at USB 2 only (480M, nothing on the 10G bus), as expected with all four USB-C pairs
  carrying DP. Without 4 lanes (2 lanes + USB 3), 4K@120 can't work.
- The 2.7 % headroom on the DPU clock (560 of 575 MHz) is small. A kernel that changes the
  clock factor or the OPP table can drop the mode again. KWin then falls back to another mode.
