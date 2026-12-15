# Zenbook A14 (UX3407QA) DSP speaker protection — work in progress

> Managed by `../../zenbook-a14` (enable / disable / rebuild for a new kernel); see `../../README.md`.

A port of [x1e-speakers](https://github.com/justririll/x1e-speakers) (an experimental project for the
Vivobook S15) to the ASUS Zenbook A14 UX3407QA (X1P42100), running Fedora 45 kernel
`7.3.8-300.fc45.aarch64` (developed and calibrated on `7.2.15-200.fc44.aarch64`). It uses the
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
this is a first install (`sudo ../../zenbook-a14 enable speaker --variant <V>`, then
reboot). Run the Stage A1 checks first. In particular, `sp-tplg` must load with no
`-EINVAL` / widget load error, which would mean the 0005 port is wrong. Also run
`scripts/vi_check.py` before stage B.

**2026-12-01: ported to 7.3.6-300.fc45.** Upstream 7.3.6 merged 0001's change (V/I sense port:
`max_ch = 2`, `ch_mask = 0x3`; only our comment differs), so **0001 is dropped**. The other 13
keep their file names, so 0014 is still the stage B patch. 0002-0012 and 0014 rebase with
unchanged diffs. **0013 was merged by hand:** 7.3.6 adds `g_apm = NULL` to `apm_remove()`, and
0013 adds its debugfs teardown at the same spot. Both are kept, debugfs first (see "What was
verified"). Built and checked offline. Not booted on 7.3.6 yet, and speaker protection is still not
installed, so the 7.3.4 notes above apply: Stage A1 checks (`sp-tplg` with no `-EINVAL`), then
`scripts/vi_check.py` before stage B.

**2026-12-15: ported to 7.3.8-300.fc45.** Upstream 7.3.8 changed 4 of the patched files
(`q6apm-dai.c`, `audioreach.c`, `topology.c`, `x1e80100.c`), but none of the code the patches
change. All 13 patches rebase onto v7.3.8 with identical diffs: only `index` lines and hunk
offsets moved. Built and checked offline (see "What was verified"). Not booted on 7.3.8, and
speaker protection is still not installed, so the 7.3.4 notes above apply.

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
- Patches (7.3.6, kernel.org stable `v7.3.6` 1a0388846): upstream changed `wsa884x.c` (0001's
  V/I port change, now upstream; `devm_pm_runtime_enable()` in probe) and `q6apm.c` (drvdata is
  set after the idrs are initialised, `g_apm = NULL` on remove, `apm_callback()` returns early
  without drvdata). It also changed `q6prm.c` (the same NULL check) and `sdm845.c`, which we
  don't patch or build. Applied to v7.3.4 and rebased onto v7.3.6: 0001 conflicts only in its
  comment and is dropped. `git range-diff` shows 0002-0012 and 0014 identical. 0013 conflicts in
  `apm_remove()` and keeps both sides: debugfs is removed first (so no GET_CFG can start during
  teardown), then `g_apm = NULL`. None of the patches touch runtime PM, the probe order or
  `g_apm`, and `struct q6apm` still only gains trailing fields.
- Modules (7.3.6-300.fc45): built with `zenbook-a14 rebuild` (stage A = 12 patches, stage B =
  13). Vanilla `v7.3.6` builds have code identical to Fedora's 7.3.6 modules. Compared with the
  7.3.4 builds: stage A/B `snd-soc-x1e80100` and `zenbook_sp_overlay` are identical in every
  section; `snd-q6apm` differs in the same sections as Fedora 7.3.4 vs 7.3.6; `snd-soc-wsa884x`
  differs only in `.text` (Fedora's also differs in `.data`/`.rodata`, which 0001 already
  changed); `q6apm-dai` also differs in `.rodata`, but only in the `/usr/src/kernels/<kver>` path
  string. W=1 build of the full stage B tree: no warnings. The live 7.3.6 tree passes the
  installer's checksum, vermagic and DT checks, and every overlay label resolves in it.
- Patches (7.3.8, kernel.org stable `v7.3.8` 5c9866169944): upstream changed `q6apm-dai.c` (a
  buffer-size check in `q6apm_dai_compr_set_params()`, compressed offload only), `audioreach.c`
  (S24_LE is sent as 24 valid bits in a 32-bit container, in the PCM and shmem media formats; the
  V/I capture is S32_LE and isn't affected), `topology.c` (`audioreach_connect_sub_graphs()` only
  clears a link on disconnect if this control made it) and `x1e80100.c` (a new `snd_exit()` for
  the headset jack). It also changed `common.c/h`, `q6asm*.c` and `q6dsp-lpass-clocks.c`, which
  we don't patch or build. Applied to v7.3.6 and rebased onto v7.3.8: no conflicts, and
  `git range-diff` shows all 13 patches identical. The exported series, applied to a clean v7.3.8 in
  order, gives the same tree as the rebase.
- Modules (7.3.8-300.fc45): built with `zenbook-a14 rebuild` (stage A = 12 patches, stage B =
  13). Vanilla `v7.3.8` builds have code identical to Fedora's 7.3.8 modules. Compared with the
  7.3.6 builds, section by section: `snd-soc-wsa884x` and `zenbook_sp_overlay` are identical;
  `snd-soc-x1e80100` (A and B) differs in the same sections as Fedora 7.3.6 vs 7.3.8; `q6apm-dai`
  in `.text` like Fedora's, plus `.rodata` (only the `/usr/src/kernels/<kver>` path strings);
  `snd-q6apm` in the same sections as Fedora's, plus `__patchable_function_entries`, because
  `audioreach_shmem_set_media_format()` is no longer inlined in the patched build (one more
  ftrace entry). W=1 builds of the full stage B tree and the overlay: no warnings. The live 7.3.8
  tree passes the installer's checksum, vermagic and DT checks (steps 1-2, run read-only).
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

## Enable (one command)
`sudo ../../zenbook-a14 enable speaker --variant production-cal80`, then one reboot, sets up
everything: stage A (`install/install.sh production`), then stage B with the calibrated 80 C
topology (`install/stageB/stageB-enable.sh production-cal80`). The other stage B variants
(`thermaltest-cal`, `production-cal`) work the same way. If stage A is already installed it only
adds or switches stage B. If stage B fails, stage A stays installed and the ceiling stays in
place. `--variant ftm|test|production` installs stage A only, which is the step-by-step path of
the Plan above.

That path is still the one to use on a kernel that has never run with protection (7.3.x so far):
it gives you a reboot to run the Stage A1 checks (`sp-tplg` loads with no `-EINVAL`) and
`scripts/vi_check.py` before the ceiling is lifted. In the one-command path, the kernel's
interlocks keep the ceiling if the SP topology or the V/I link doesn't come up, but they can't
check that the V/I data is right.

## Kernel update (already installed)
Boot the new kernel (it runs stock audio with the caps), then run `sudo install/install.sh` with
**no variant**, then reboot. Because the setup is already installed, the script only adds the
running kernel's modules from `kernels/<running kernel>/`. If Stage B is enabled, it also adds the
Stage B machine driver with the 0 dB cap. The topology variant, the service, the modprobe options
and the PipeWire setup are kept. Older kernels keep their own modules. There must be a bundle for
the running kernel (`zenbook-a14 rebuild`).

To build for a new kernel, run `zenbook-a14 rebuild <kernel> speaker`. It takes the patches from
`kernels/<kernel>/patches/` if that exists, otherwise from the newest kernel dir, and checks each
patched file against the patches' `index` lines (pre-image blobs of `BASE`). If nothing changed
upstream it writes `kernels/<kernel>/` (patches + BASE copied, modules, stageB/, SHA256SUMS).
If something changed it stops and saves the upstream diff. The patches then need porting by hand:
1. Fetch the new tag's `sound/soc/qcom/`, `sound/soc/codecs/wsa884x.c` and
   `include/uapi/sound/snd_ar_tokens.h`. A sparse shallow clone of the stable tree is enough (rebuild
   caches one in `~/.cache/zenbook-a14/src/<tag>`). If the clone stalls, fetch only the 13 files the
   build uses from
   `https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/plain/<path>?h=<tag>` and check
   each with `git hash-object` against the pre-image blob in the patches' `index` lines.
2. Commit the old `BASE`'s files, then the new tag's, in a scratch git repo. `git am` the newest
   kernel's patches on the old commit (they apply cleanly there), then `git rebase` onto the new
   one and fix the conflicts. (`git am -3` straight onto the new tag fails: the repo lacks the
   pre-image blobs.) `git range-diff` then shows what changed per patch. Export the series with
   `git format-patch --zero-commit`. Keep the file names: the stage split is by name (0014-*).
3. Put the ported series into `kernels/<kernel>/patches/` and the tag it applies to into
   `kernels/<kernel>/BASE`, then run `zenbook-a14 rebuild <kernel> speaker`. It builds the same tag
   unpatched and compares its code sections with the Fedora modules, then Stage A from every patch
   but 0014-*, Stage B's `snd-soc-x1e80100` from all of them, and `overlay-module/`
   (`make -C /usr/src/kernels/<kver> M=<dir> modules`, in `~/.cache/zenbook-a14/work/`).
   Copy the patched files' BASE sources into `kernels/<kernel>/vanilla/` (the same 7 paths as the
   other kernels).

## Cloning
`topology/third_party/audioreach-topology` is a git submodule pinned at d6bb205 (`build-tplg.sh`
checks for it): `git clone --recurse-submodules <url>`, or `git submodule update --init` after a
plain clone.

## Undo
Stage B first: `sudo install/stageB/stageB-disable.sh` (it restores the ceiling and the PipeWire +6 dB
limiter setup), then optionally the full uninstall:
`sudo /usr/local/lib/zenbook-sp/uninstall.sh` (or `install/uninstall.sh`), then reboot. It removes the
modules from every kernel they were added to. Nothing in /boot is changed. If audio breaks badly on
7.3.6-300.fc45, boot 7.2.11-300.fc45 from GRUB. It has no speaker bundle, so it runs stock audio
with the ceiling. The kernels that were booted with protection active (7.3.3, 7.2.15) are no longer
installed. Their bundles are still in `kernels/` (see Layout).

## Layout
- `install/`: the kernel-independent part (softdep conf, 3 topologies, service,
  install/select/uninstall, `stageB/`: calibrated topologies, modprobe/PipeWire conf, scripts) +
  SHA256SUMS
- `kernels/<kernel>/`: everything built for one Fedora kernel. `patches/` (the series), `BASE`
  (the upstream tag it applies to), `modules/` (Stage A: 4 patched modules + the overlay module),
  `stageB/snd-soc-x1e80100.ko` (Stage B machine driver), `SHA256SUMS` (checked by the installers),
  `vanilla/` (the unpatched BASE sources of the patched files)

  | kernel | BASE | patches | from |
  |---|---|---|---|
  | 7.3.8-300.fc45 | v7.3.8 | 13: the 7.3.6 series, rebased with identical diffs | 2026-12-15 port |
  | 7.3.6-300.fc45 | v7.3.6 | 13: 0001 dropped (upstream), 0013 merged with upstream's `apm_remove()` | 2026-12-01 port |
  | 7.3.4-300.fc45 | v7.3.4 | 14: the reference's 10 plus build shim, interlocks, debugfs, Stage B 0 dB cap; 0005 re-ported | commit 07cdb36 |
  | 7.3.3-300.fc45 | v7.3.3 | 14 | a3d10d5 |
  | 7.3.3-200.fc44 | v7.3.3 | 14 (same series) | f3b01bb |
  | 7.2.15-200.fc44 | v7.2.15 | 13 (no Stage B cap patch yet) | cf946dd |

  The 7.3.3 and 7.2.15 ones are no longer installed and are kept for reference. Their BASE was inferred from
  the tag (the BASE file came later) and checked: their `vanilla/` files match it blob for blob.
- `overlay-module/`: source of zenbook_sp_overlay.ko (embeds the compiled dt/ overlay)
- `acdb/`: SP params extracted from the Windows ACDB. This is Qualcomm/ASUS data, included only
  for interoperability. The topologies' calibration blobs are built from it.
- `scripts/`: the ACDB extractor, decoder, blob generator and V/I check (written for this port)
- `dt/`, `topology/`: the overlay source, the Zenbook SP m4 and the SP templates from x1e-speakers
- Build sources: 7.3.8, 7.3.6, 7.3.4 and 7.3.3 are from kernel.org stable `v7.3.8` / `v7.3.6` / `v7.3.4` / `v7.3.3` (checked against
  Fedora's binaries), 7.2.15
  was from the Fedora SRPM on koji, and `linux-msm/audioreach-topology` is at d6bb205
