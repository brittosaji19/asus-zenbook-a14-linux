# Zenbook A14 (UX3407QA) DSP speaker protection — work in progress

> Managed by ../zenbook-a14/zenbook-a14 (enable / disable / rebuild for a new kernel); see its README.

A port of [x1e-speakers](https://github.com/justririll/x1e-speakers) (an experimental project for the
Vivobook S15) to the ASUS Zenbook A14 UX3407QA (X1P42100), running Fedora 45 kernel
`7.3.4-300.fc45.aarch64` (developed and calibrated on `7.2.15-200.fc44.aarch64`). It uses the
**Zenbook's own** speaker calibration, taken from the Windows driver's `acdb_cal.acdb`, which ships
in the `qcacsp_crd8380` 1.0.4516.4000 package and binds to `SUBSYS_12A41043`.

**Status (2026-11-10): DONE. production-cal80 is live (80 C target, calibrated). The thermal test PASSED. The ceiling is lifted
with calibrated protection.**

**2026-11-16: rebuilt for 7.3.3-200.fc44.** In four boots on that kernel, the kernel log showed
the overlay applied, the SP topology loaded and "speaker protection active: PA limit lifted, WSA
digital volume limited to 0 dB".

**2026-11-17: rebuilt for 7.3.3-300.fc45 (Fedora 45).** It is the same upstream 7.3.3 and the same
14 patches, rebuilt against the fc45 kernel headers. It is checked offline (see "What was
verified") but has not been booted on fc45 yet. After `sudo install/install.sh` and a reboot,
repeat the Stage A1 log checks and `scripts/vi_check.py` before trusting the lifted ceiling. The
calibration and thermal results below are from 7.2.15. The topology and calibration don't depend
on the kernel and are unchanged.

**2026-11-21: ported to 7.3.4-300.fc45.** Upstream 7.3.4 changed 4 of the patched files. 13
patches carry over unchanged (only line offsets moved). **0005 was re-ported by hand:** 7.3.4
adds its own fix for the module-config blob over-read, but it reads the blob size the other way
(see "What was verified"). Unpatched, 7.3.4 would reject the SP calibration blob. It is checked
offline but has not been booted on 7.3.4 yet. Speaker protection is not installed right now, so
this is a first install (`sudo ../zenbook-a14/zenbook-a14 enable speaker --variant <V>`, then
reboot). Run the Stage A1 checks first. In particular, `sp-tplg` must load with no
`-EINVAL` / widget load error, which would mean the 0005 port is wrong. Also run
`scripts/vi_check.py` before stage B.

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
- Modules (7.2.15): a vanilla build from Fedora's own SRPM (rpm digests OK, Fedora's patch doesn't
  touch sound/) has code identical to the installed modules. The only differences are path strings.
- Modules (7.3.3): a vanilla build from kernel.org stable `v7.3.3` (d50d994bf) has `.text`, `.data`,
  `.init.text` and `.exit.text` identical to Fedora's 7.3.3 `snd-soc-wsa884x`, `snd-q6apm`,
  `q6apm-dai` and `snd-soc-x1e80100`. `.rodata` differs only in the `slab.h` path string. Same GCC
  16.2.1 as Fedora's build. No MODVERSIONS (all CRCs are 0).
- Modules (7.3.3-300.fc45): the fc45 kernel is the same upstream 7.3.3, and its config matches fc44
  apart from the binutils/rustc versions and the build salt. A vanilla build against the fc45
  headers matches Fedora's fc45 modules in the same way: only the `slab.h`/`ucopysize.h` path
  strings differ. The patched fc45 builds (Stage A, Stage B, overlay) have code identical to the
  fc44 builds that were booted. Only the kernel-dir path strings and vermagic differ. All 14
  patches apply unchanged.
- Patches (7.2): 8 of 10 applied cleanly. 0006 and 0007 were rebased by hand for 7.2. Builds have zero
  warnings at W=1.
- Patches (7.3.3): 0001-0008, 0011 and 0013 apply unchanged. Three were rebased by hand:
  - 0009: 7.3 adds tokens 262-276 (TDM/audio-if), so tokens 277-280 now come after 276. The values
    are unchanged.
  - 0010: 7.3 rewrote the V/I channel map loop as a physical-to-logical map. The Isense-first swap is
    applied to the new loop.
  - 0012: 7.3 made `fw` a `__free(firmware)` variable in `audioreach_tplg_init`.

  0014 is new: the Stage B 0 dB WSA digital volume cap. It used to exist only in the Stage B binary.
  Builds have zero warnings at W=1.
- Patches (7.3.4, kernel.org stable `v7.3.4` 7595a62d4): upstream changed `wsa884x.c` (hwmon temp
  range is now the -10..150 C trim range, was 5..45 C), `q6apm-dai.c` (hw pointer modulo periods),
  `q6apm.c` (pos-buf unmap token, unmap on component remove) and `topology.c` (its own
  module-config blob fix). On rebase, 0001-0004 and 0006-0014 merge without conflict. Each one's
  diff is identical to its 7.3.3 version apart from line numbers. The 7.3.4 changes don't touch
  the code they rely on. 0003's S32_LE change is separate from the pointer fix. 0013's GET_CFG
  debugfs path doesn't use the unmap path. No header or struct changed.
  - 0005 conflicts with upstream's blob fix. Upstream reads the MODULE_CFG array `size` as the
    byte count of `data[]` (header excluded) and requires `16 + size` bytes to remain. Our
    topology (`zenbook_sp_blob.py`) writes the whole element size, header included, as every
    vendor array in that walk does. Our `audioreach_set_module_config()` sends `size - 16`. In
    all 6 shipped topologies, both SP blobs (RX 5840-5864 B, VI 1400-1480 B) are the last
    element of the widget private data. Upstream's check would therefore return -EINVAL on
    every one, and the ported check accepts all of them. The port keeps the header-inclusive
    size, with an overflow-safe bound. It also keeps upstream's zero-size walk guard and its
    IS_ERR handling, which clears `mod->data`, and drops our older IS_ERR hunk.
- Modules (7.3.4-300.fc45): built with `zenbook-a14 rebuild`. Vanilla `v7.3.4` builds have code
  identical to Fedora's 7.3.4 modules, using the same GCC 16.2.1 20261029. In the patched builds,
  stage A/B `snd-soc-x1e80100` and `zenbook_sp_overlay` have every section identical to the
  7.3.3-300.fc45 builds. The other three modules differ in the same sections as vanilla v7.3.3
  vs v7.3.4, so all of their differences come from upstream. W=1 gives no compiler warnings, only
  kbuild's "pahole version differs" notice. pahole isn't installed, so no module has `.BTF`, the
  same as the builds that were booted. The live 7.3.4 tree passes every installer DT check (same
  phandles, pack-mode and dai-cells).
- 7.3 upstream changes checked against the patches:
  - Codec DMA `active_channels_mask` and the SP V/I map are now derived from a physical
    `channel_map`. Every WSA path here uses a contiguous map (RX FL/FR, V/I 2ch S32_LE), so the
    mask (0b11) and the V/I map [2,1,4,3] are the same as on 7.2.15.
  - The stock modules that import `snd-q6apm` (`q6apm-lpass-dais`, `q6prm`) don't use any struct
    the patches change. `struct q6apm` only gains trailing fields.
- Topology: rebuilding the stock T14s m4 gives a file byte-identical to what the laptop loads. The SP
  topology is the same size and layout as the reference's, differing only in the calibration blobs.
  R0/T0 decoded from the binary: 8.016 / 7.981 Ω.
- DT: the boot DTB is embedded in `vmlinuz` (`kernel-uki-dtbloader`, systemd-stub `.dtbauto`), so
  `/boot/dtb-*` is NOT used and nothing in /boot is edited. `zenbook_sp_overlay.ko` (softdep before
  `soundwire_qcom` / `snd_soc_x1e80100`) applies the V/I overlay to the live tree at boot. It is all
  or nothing: it does nothing if the SoundWire master or the card is already bound. The installer
  pins the live stock values the overlay replaces. The overlay diff (fdtoverlay on the matching DTB)
  changes only the intended audio properties. The fc45 `x1p42100-asus-zenbook-a14.dtb` is
  byte-identical to the fc44 one, and the live fc45 tree passes the same checks. On 7.3.3 the live tree passes every installer check
  (same phandles). The embedded `wsa_vi_dtbo.h` is byte-identical to `dtc -@` output, and
  fdtoverlay on the 7.3.3 `x1p42100-asus-zenbook-a14.dtb` changes only the same audio properties.

## Safety interlocks added (beyond the reference)
1. The patched `snd-q6apm` loads `X1E80100-ASUS-Zenbook-A14-sp-tplg.bin`. Stock kernels never see the
   SP topology. Kernels up to 7.3.3 still have the 4x blob over-read bug that patch 0005 fixes. 7.3.4
   has its own fix, but that fix reads the blob size differently and rejects the SP blob.
2. `snd_soc_x1e80100 speaker_protection=1` lifts the caps only if the DT has `wsa-vi-dai-link` AND the
   topology has the `sp_rx` widget. Otherwise the caps stay and a warning is logged.
3. `snd_soc_wsa884x pa_dre_gain=1` (+21 dB) applies only if the amp's DT node has the V/I DAI cell AND
   `sp_rx` is loaded.
4. The service exits cleanly (it never mutes) on stock modules, a stock DTB, or without the SP topology.
5. The debugfs raw param interface is GET-only (SET removed).
   The runtime overlay module refuses to apply late, so a half-changed tree is never possible.
6. Everything is per-kernel-version. A kernel update returns to stock audio, with the caps in place
   (the stock modules ignore the modprobe options as "unknown parameter").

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

## Kernel update (already installed)
Boot the new kernel (it runs stock audio with the caps), then run `sudo install/install.sh` with
**no variant**, then reboot. Because the setup is already installed, the script only adds this
bundle's modules for the running kernel. If Stage B is enabled, it also adds the Stage B machine
driver with the 0 dB cap. The topology variant, the service, the modprobe options and the PipeWire
setup are kept. Older kernels keep their own modules. The bundle must have been built for the
running kernel.

To rebuild for a new kernel:
1. Fetch the new tag's `sound/soc/qcom/`, `sound/soc/codecs/wsa884x.c` and
   `include/uapi/sound/snd_ar_tokens.h`. A sparse shallow clone of the stable tree is enough. If
   the clone stalls, fetch only the 13 files the build uses from
   `https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/plain/<path>?h=<tag>` and check
   each with `git hash-object` against the pre-image blob in the patches' `index` lines.
2. Apply the patches with `git am kernel/*.patch`.
3. Build `snd-soc-wsa884x`, `snd-q6apm` (`q6apm.o audioreach.o topology.o`), `q6apm-dai` and
   `snd-soc-x1e80100` out of tree:
   `make -C /usr/src/kernels/<kver> M=<dir> W=1 modules`.
   Build Stage A from 0001-0013, Stage B's `snd-soc-x1e80100` from 0001-0014, and `overlay-module/`.
4. Build the same tag unpatched and compare its code sections with the Fedora modules.
5. Bump `KVER` in `install.sh` and `stageB-enable.sh`, then regenerate both `SHA256SUMS` files.
6. Put the tag the patches now apply to into `kernel/BASE`. `zenbook-a14 rebuild` checks each
   patched file against the patches' `index` lines and stops if upstream changed one. When
   nothing changed, it does steps 1 and 3-5 itself.

## Cloning
`topology/third_party/audioreach-topology` is a git submodule pinned at d6bb205 (`build-tplg.sh`
checks for it): `git clone --recurse-submodules <url>`, or `git submodule update --init` after a
plain clone.

## Undo
Stage B first: `sudo install/stageB/stageB-disable.sh` (it restores the ceiling and the PipeWire +6 dB
limiter setup), then optionally the full uninstall:
`sudo /usr/local/lib/zenbook-sp/uninstall.sh` (or `install/uninstall.sh`), then reboot. It removes the
modules from every kernel they were added to. Nothing in /boot is changed. If audio breaks badly on
7.3.4-300.fc45, boot 7.2.11-300.fc45 from GRUB. It has no speaker bundle, so it runs stock audio
with the ceiling. The kernels that were booted with protection active (7.3.3, 7.2.15) are no longer
installed. Each kernel's bundle is in git history (243fac3 for 7.3.3-300.fc45, 787d8ca for
7.3.3-200.fc44, d341d48 for 7.2.15).

## Layout
- `install/`: the bundle (5 modules incl. the overlay module, softdep conf, 3 topologies, service,
  install/select/uninstall) + SHA256SUMS
- `overlay-module/`: source of zenbook_sp_overlay.ko (embeds the compiled dt/ overlay)
- `kernel/`: 14 patches on vanilla 7.3.4 (`kernel/BASE`): the reference's 10 plus build shim,
  interlocks, debugfs, and the Stage B 0 dB volume cap. The 7.3.3 and 7.2.15 series are in git
  history.
- `kernel-src/vanilla/`: the unpatched 7.3.4 sources of the machine driver, the codec and the
  headers they need
- `acdb/`: SP params extracted from the Windows ACDB (Qualcomm/ASUS data, local use only)
- `scripts/`: the ACDB extractor, decoder, blob generator and V/I check (written for this port)
- `dt/`, `topology/`: the overlay source, the Zenbook SP m4 and the SP templates from x1e-speakers
- Build sources: 7.3.4 and 7.3.3 are from kernel.org stable `v7.3.4` / `v7.3.3` (checked against
  Fedora's binaries), 7.2.15
  was from the Fedora SRPM on koji, and `linux-msm/audioreach-topology` is at d6bb205
