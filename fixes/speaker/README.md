# Zenbook A14 (UX3407QA) DSP speaker protection — work in progress

A port of [x1e-speakers](https://github.com/justririll/x1e-speakers) (an experimental project for the
Vivobook S15) to the ASUS Zenbook A14 UX3407QA (X1P42100), running Fedora 44 kernel
`7.2.15-200.fc44.aarch64`. It uses the **Zenbook's own** speaker calibration, taken from the Windows
driver's `acdb_cal.acdb`, which ships in the `qcacsp_crd8380` 1.0.4516.4000 package and binds to
`SUBSYS_12A41043`.

**Status (2026-11-10): DONE. production-cal80 is live (80 C target, calibrated). The thermal test PASSED. The ceiling is lifted
with calibrated protection.**

## Results on this unit
- The V/I feedback is real: corr 0.98, and repeatable to 0.05%.
- Coil R at the 16 Hz SP pilot (lock-in, cold): **7.418 / 7.590 Ohm**. The ACDB r0_safe (8.016 / 7.981)
  is 8% / 5% too high, which made the DSP read the coils about 30 C too cold (FTM: 4.5-9 C at 40 C
  amps). The calibration uses the pilot values at T0 = 41 / 40 C (the amp sensor, conservative).
- The DSP FTM only works with audio playing (the pilot is off on silence, pt_lvl_switch). With a
  tone it matches the lock-in within 0.2-2% (status 2 -> 3 -> 4 = wait -> measure -> done).
- Thermal test (50 C target, -12 dBFS pink ~0.9 W, 67 s): attenuation started at an independent
  estimate of 51.6-53 C, then held 52.4 / 51.3 C (up to -5.8 dB). The peak was 54.3 C, and there was no
  V/I loss. Output at 0 dB digital was +0.6 dB vs the SP model.
- Production choice: an 80 C target (about 15 C margin to the 100 C rating, given ~2.5 C hold offset +
  ~2 C overshoot). The vendor 90 C is available as `production-cal`. WSA digital volume stays at 81
  (-3 dB headroom vs the excursion model). The kernel caps it at 84 (0 dB) under protection.

## Zenbook vs Vivobook speaker data (from each Windows ACDB)
| | Zenbook A14 | Vivobook S15 |
|---|---|---|
| R0 (25 °C) | 8.016 / 7.981 Ω | 7.345 / 7.567 Ω |
| thermal target | 90 °C | 80 °C |
| Xmax | 0.6 mm | 0.4 mm |
| Pmax | 10 W | 8 W |
| Fres | ~500 Hz | ~520 Hz |
| pilot tone | 16 Hz | 40 Hz |
| 1/alpha | 289 | — |

## What was verified
- Modules: a vanilla build from Fedora's own SRPM (rpm digests OK, Fedora's patch doesn't touch sound/)
  has code identical to the installed modules. The only differences are path strings.
- Patches: 8 of 10 applied cleanly. 0006 and 0007 were rebased by hand for 7.2. Builds have zero
  warnings at W=1.
- Topology: rebuilding the stock T14s m4 gives a file byte-identical to what the laptop loads. The SP
  topology is the same size and layout as the reference's, differing only in the calibration blobs.
  R0/T0 decoded from the binary: 8.016 / 7.981 Ω.
- DT: the boot DTB is embedded in `vmlinuz` (`kernel-uki-dtbloader`, systemd-stub `.dtbauto`), so
  `/boot/dtb-*` is NOT used and nothing in /boot is edited. `zenbook_sp_overlay.ko` (softdep before
  `soundwire_qcom` / `snd_soc_x1e80100`) applies the V/I overlay to the live tree at boot. It is all
  or nothing: it does nothing if the SoundWire master or the card is already bound. The installer
  pins the live stock values the overlay replaces. The overlay diff (fdtoverlay on the matching DTB)
  changes only the intended audio properties.

## Safety interlocks added (beyond the reference)
1. The patched `snd-q6apm` loads `X1E80100-ASUS-Zenbook-A14-sp-tplg.bin`. Stock kernels never see the
   SP topology, and they still have the 4x blob over-read bug that patch 0005 fixes.
2. `snd_soc_x1e80100 speaker_protection=1` lifts the caps only if the DT has `wsa-vi-dai-link` AND the
   topology has the `sp_rx` widget. Otherwise the caps stay and a warning is logged.
3. `snd_soc_wsa884x pa_dre_gain=1` (+21 dB) applies only if the amp's DT node has the V/I DAI cell AND
   `sp_rx` is loaded.
4. The service exits cleanly (it never mutes) on stock modules, a stock DTB, or without the SP topology.
5. The debugfs raw param interface is GET-only (SET removed).
   The runtime overlay module refuses to apply late, so a half-changed tree is never possible.
6. Everything is per-kernel-version. A kernel update returns to stock audio, with the caps in place.

## Plan
- **Stage A1** `sudo install/install.sh ftm`, then reboot. Factory test mode: the DSP measures coil R.
  Check `journalctl -b -k | grep -iE 'zenbook_sp_overlay|speaker protection|sp-tplg|wsa884x'`, the
  service journal, and that `/sys/firmware/devicetree/base/sound/wsa-vi-dai-link` exists.
  Read the FTM params from `/sys/kernel/debug/q6apm/param` (VI iid 0x61a3, pid 0x080011FA). Expect
  ~8 Ω per coil.
- **Stage A2** `sudo /usr/local/lib/zenbook-sp/select-variant.sh test`, then reboot (35 °C / 0.15 mm
  limits). Play quiet tones and `scripts/vi_check.py`: V/I data present, R ≈ 8 Ω cold, and bass
  attenuated by the 0.15 mm Xmax.
- **Stage B (only with explicit user OK)** `/etc/modprobe.d/zenbook-sp.conf` with
  `options snd_soc_x1e80100 speaker_protection=1` and `options snd_soc_wsa884x pa_dre_gain=1`, using the
  test topology first at LOW volume (~20 dB louder per slider step), then `production`. Also remove or
  zero the WirePlumber +6 dB DSP (`~/.config/wireplumber/wireplumber.conf.d/60-zenbook-a14-speaker-dsp.conf`).

## Cloning
`topology/third_party/audioreach-topology` is a git submodule pinned at d6bb205 (`build-tplg.sh`
checks for it): `git clone --recurse-submodules <url>`, or `git submodule update --init` after a
plain clone.

## Undo
Stage B first: `sudo install/stageB/stageB-disable.sh` (it restores the ceiling and the PipeWire +6 dB
limiter setup), then optionally the full uninstall:
`sudo /usr/local/lib/zenbook-sp/uninstall.sh` (or `install/uninstall.sh`), then reboot. Nothing in /boot is changed. If audio
breaks badly, the 7.2.14 kernel in GRUB is untouched.

## Layout
- `install/`: the bundle (5 modules incl. the overlay module, softdep conf, 3 topologies, service,
  install/select/uninstall) + SHA256SUMS
- `overlay-module/`: source of zenbook_sp_overlay.ko (embeds the compiled dt/ overlay)
- `kernel/`: 13 patches on vanilla 7.2.15 (the reference's 10 plus build shim, interlocks, debugfs)
- `acdb/`: SP params extracted from the Windows ACDB (Qualcomm/ASUS data, local use only)
- `scripts/`: the ACDB extractor, decoder, blob generator and V/I check (written for this port)
- `dt/`, `topology/`: the overlay source, the Zenbook SP m4 and the SP templates from x1e-speakers
- Build sources: the Fedora SRPM is from koji, and `linux-msm/audioreach-topology` is at d6bb205
