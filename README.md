# zenbook-a14: every Zenbook A14 (UX3407QA) Linux workaround, in one tree

> [!CAUTION]
> **Use at your own risk. These fixes can crash your system, lose unsaved work or damage your
> hardware.**
>
> This is an unofficial, personal set of workarounds for **one** laptop: the ASUS Zenbook A14
> **UX3407QA** (Snapdragon X1P42100), firmware UX3407QA.315, running Fedora 44/45 aarch64 with the
> exact kernels listed below. It is not affiliated with or endorsed by ASUS, Qualcomm or Fedora. It
> comes with **no warranty of any kind**, and you alone are responsible for what it does to your
> machine.
>
> What enabling it does:
> - **It replaces in-kernel drivers with patched builds** and loads out-of-tree modules. These
>   modules change the live device tree, write private kernel structures (`lid`) and make a
>   secure-monitor register write (`pdc`). A bug in any of them can freeze the machine. One early
>   camera test did exactly that.
> - **It drives the embedded controller directly over I²C** (`ec`) to control the fan. If that
>   goes wrong, the fan can stay off when it should be running. Watch your temperatures after
>   enabling it.
> - **It can destroy your speakers.** `speaker-stage-b` lifts the kernel's amplifier limits
>   (+21 dB) and relies on DSP speaker protection that was calibrated on *my* unit. Never enable
>   stage B before you've verified the protection on your own unit (see
>   `fixes/speaker/README.md`).
> - **It forces power-management state** (`socsleep`): it forces `sync_state()`, turns off wakeup
>   sources and unbinds USB controllers around suspend.
> - **It turns on CPU frequency scaling** (`cpufreq`): Fedora ships the driver but never loads it,
>   so without the fix the CPUs never change speed.
> - **Some bundles are built but not yet tested on the hardware.** Speaker and camera on 7.3.6
>   and 7.3.8 are among them; see the "Verified" notes below.
>
> Before you start:
> - Keep a stock fallback kernel in GRUB, and have backups.
> - Read each fix's README.
> - Run the `install/*-test.sh` scripts, which only affect the current boot, before `enable`.
> - Remember that `sudo zenbook-a14 disable` returns you to stock Fedora.
>
> **Don't use this on any other model** (including the Snapdragon X Elite Zenbook A14), **distro or
> kernel.** The prebuilt modules only match the exact Fedora kernel they were built for.

Each fix lives in `fixes/<FIX>/` (sources, tests, notes). The `zenbook-a14` script at the top is
the one place you enable, disable and rebuild them from.

```
zenbook-a14 status
sudo zenbook-a14 enable  [FIX...] [--variant V]
sudo zenbook-a14 disable [FIX...]
zenbook-a14 rebuild [KERNEL] [FIX...]        # as your user, not with sudo
```

| FIX | what | directory | per kernel |
|---|---|---|---|
| pdc | erratic keyboard on 7.3.5+: GPIO interrupt storm, PDC reset to pass-through mode | fixes/pdc | yes |
| poweroff | power off with PSCI SYSTEM_OFF instead of UEFI (on its own it did NOT stop Shut Down restarting; see ec) | fixes/poweroff | yes |
| lid | closing the lid suspends on 7.3 (lid IRQ dual-edge fix) | fixes/lid | yes |
| ec | fan follows the real CPU temperature; EC told about suspend, and (2026-12-02, untested) about power-off | fixes/ec | no |
| socsleep | SoC reaches deep sleep: stuck sync_state() forced, two false wake sources off; a dead USB-C xHCI is re-bound before suspend | fixes/socsleep | no |
| cpufreq | CPU frequency scaling: Fedora never loads scmi-cpufreq, so the CPUs never change speed; loaded at boot | fixes/cpufreq | no |
| fnkeys | Fn keys: brightness, keyboard backlight, touchpad toggle | fixes/fnkeys | no |
| soundwire | upstream fix for a SoundWire clock-stop IRQ race (6c067677192f); the speaker drop-outs it targeted are NOT fixed yet; Fedora has it from 7.3.8 | fixes/soundwire | yes |
| speaker | DSP speaker protection, volume ceiling kept (stage A) | fixes/speaker | yes |
| speaker-stage-b | ceiling lifted under calibrated protection | fixes/speaker | yes |
| camera | front camera (CAMSS, CCI, OV02C10, DT overlay) | fixes/camera | yes |

Not in the CLI: `fixes/display` (4K@120 on an external monitor) is a per-user KWin custom mode,
set up with `fixes/display/kwin-modeline.py` (no root, no kernel change).

## Layout
```
zenbook-a14                  the CLI
fixes/<FIX>/                 one fix: README, sources, install/ (scripts, units, tests + logs)
fixes/<FIX>/kernels/<KVER>/  everything built for one Fedora kernel (only the per-kernel fixes)
```
`<KVER>` is the full Fedora release (`uname -r`, e.g. `7.3.4-300.fc45.aarch64`). What a kernel dir
holds:

| fix | kernels/<KVER>/ | kernels so far |
|---|---|---|
| pdc | `zenbook_pdc_fix.ko`, or `NOT-NEEDED` (DT still X1E compatible, or qcom-pdc.c fixed) | 7.3.6-300.fc45, 7.3.8-300.fc45; 7.3.4-300.fc45 not needed |
| poweroff | `zenbook_psci_poweroff.ko` | 7.3.4-300.fc45, 7.3.6-300.fc45, 7.3.8-300.fc45 |
| lid | `zenbook_lid_fix.ko`, or `NOT-NEEDED` once upstream has the fix | 7.3.4-300.fc45, 7.3.6-300.fc45, 7.3.8-300.fc45 |
| soundwire | `patches/`, `BASE`, `modules/soundwire-qcom.ko`, `SHA256SUMS`, `vanilla/`, or `NOT-NEEDED` | 7.3.4-300.fc45, 7.3.6-300.fc45; 7.3.8-300.fc45 not needed |
| speaker | `patches/`, `BASE`, `modules/`, `stageB/`, `SHA256SUMS`, `vanilla/` | 7.2.15-200.fc44, 7.3.3-200.fc44, 7.3.3-300.fc45, 7.3.4-300.fc45, 7.3.6-300.fc45, 7.3.8-300.fc45 |
| camera | `patches/`, `BASE`, `modules/`, `SHA256SUMS`, `vanilla/` | 7.2.15-200.fc44, 7.3.6-300.fc45, 7.3.8-300.fc45 |

`BASE` is the upstream tag the series applies to. `vanilla/` holds the unpatched BASE sources of
the patched files. The kernel-independent fixes (ec, socsleep, cpufreq, fnkeys) have no `kernels/`.

Until 2026-11-22 the fixes were separate folders (`~/playground/zenbook-a14-*`, the CLI in
`~/playground/zenbook-a14/`). Speaker and camera were git repos. Their history is replayed in this
repo (commits prefixed `speaker:` / `camera:`).

- **enable** with no FIX does pdc poweroff lid ec socsleep cpufreq fnkeys soundwire, plus speaker / speaker-stage-b /
  camera if they are already set up. It never makes a new speaker or camera choice for you.
  - pdc, poweroff, lid and soundwire are installed for every installed kernel they have a build for
    (`fixes/<FIX>/kernels/<kernel>/`).
  - speaker and camera use their own scripts (`fixes/speaker/install/install.sh`,
    `install/stageB/stageB-enable.sh`, `fixes/camera/install/camera-enable.sh`). Those install the
    running kernel's bundle from `kernels/$(uname -r)/` only, and need a reboot.
  - A first speaker install needs a `--variant`. `ftm|test|production` installs stage A only
    (volume ceiling kept). A stage B variant (`thermaltest-cal|production-cal80|production-cal`)
    installs stage A and then stage B in one go, with one reboot:
    `sudo zenbook-a14 enable speaker --variant production-cal80`. speaker-stage-b on its own adds
    or switches stage B on an existing stage A. See the speaker README before using stage B.
- **disable** with no FIX removes everything (for all kernels) and goes back to stock Fedora.
- **rebuild** defaults to the newest installed kernel (it needs `kernel-devel` for it) and to
  pdc poweroff lid soundwire speaker camera. ec, socsleep, cpufreq and fnkeys have nothing to build.

## After a kernel update
```
sudo dnf install kernel-devel-<new>   # if dnf didn't already
zenbook-a14 rebuild                   # builds for the newest installed kernel
sudo zenbook-a14 enable               # pdc, poweroff, lid, soundwire are now ready for the new kernel's first boot
sudo systemctl reboot
sudo zenbook-a14 enable               # on the new kernel: adds speaker / camera if set up (another reboot)
```

## What rebuild checks before it builds
- **Source:** a sparse checkout (~14 MB) of the matching stable tag (`7.3.4-300.fc45` → `v7.3.4`)
  from the GitHub mirror. Its commit must equal what kernel.org reports for the tag. The checkout
  is cached in `~/.cache/zenbook-a14/src/`.
- **lid:** the module copies private struct layouts. `module/LAYOUT-SOURCES` holds the blob ids
  of the pinctrl files they came from. If those changed, rebuild stops and saves the diff. If
  upstream sets `wakeirq_dual_edge_errata`, the fix is marked not needed for that kernel.
- **soundwire:** marked not needed once the kernel's `qcom.c` masks the IRQ before gating the
  clock (upstream 6c067677192f); otherwise gated and built like speaker and camera.
- **soundwire, speaker, camera:** the patches come from `kernels/<kernel>/patches/` if that exists (ported by
  hand, or built before), else from the newest kernel dir. Every file a patch touches must be
  byte-identical to the version the patches were written for (the `index` lines in the patches;
  base tag in `BASE`). If not, rebuild stops and writes
  `~/.cache/zenbook-a14/work/<kernel>/<fix>-upstream.diff`. The patches then need porting and
  review by hand: put the ported series in `kernels/<kernel>/patches/`, its tag in
  `kernels/<kernel>/BASE`, and rebuild. Nothing in the tree is changed before that.
- When the gate passes, rebuild then:
  - builds the unpatched sources and requires the code (.text .data .init.text .exit.text) to be
    identical to Fedora's shipped modules, so a patched module can't silently drop a Fedora change;
  - builds the patched soundwire-qcom, speaker stage A (patches 0001-0013) and stage B
    (0001-0014), the patched camera drivers and the overlay modules;
  - only then writes `kernels/<kernel>/`: the modules, a copy of the patches + BASE they were
    built from, and `SHA256SUMS` (which the installers check). Other kernels' dirs are never
    touched. Commit the new dir once it's verified.
- Builds run in `~/.cache/zenbook-a14/work/<kernel>/`, never inside the tree. kbuild's `clean`
  deletes every .ko under M=, which wiped poweroff's module bundle once on 2026-11-19
  (restored byte-identical).

## Verified 2026-11-19 (kernel 7.3.4-300.fc45)
- `rebuild`: poweroff and lid built (lid: pinctrl layouts unchanged since v7.3.3). The new builds'
  code is identical to the installed modules.
- speaker: **stopped**. 7.3.4 changed wsa884x.c (temperature valid range), q6apm.c / q6apm-dai.c
  (hw pointer), and topology.c (upstream now has its own module-config blob fix, overlapping
  patch 0005). The patches need porting to v7.3.4. Until then: stock audio with the ceiling.
  - 2026-11-21: ported (`BASE` = v7.3.4). 0005 was re-ported over upstream's blob fix,
    which reads the blob size differently (see the speaker README). The other 13 patches were
    unchanged. `rebuild 7.3.4-300.fc45.aarch64 speaker` passes and the bundle is built for
    7.3.4. It has not been booted yet.
- camera: **stopped**. camss.c and camss-vfe.c changed since v7.2.15. Port needed.
- Build recipes: unpatched v7.3.4 builds of all 4 speaker and 3 camera modules have code
  identical to Fedora's. The patched speaker stage A/B (on v7.3.3) and both overlay modules
  compile against the 7.3.4 headers. A patched module correctly fails the Fedora comparison.
- `SHA256SUMS` regeneration reproduces the existing files byte for byte.

## Verified 2026-11-22 (after the move to one tree)
- `rebuild 7.3.4-300.fc45.aarch64` from the new tree: poweroff, lid and all 6 speaker modules are
  byte-identical to the committed (installed) ones. Camera stops at the patch gate, as before, and
  creates no kernel dir.
- New-kernel patch selection (newest kernel's patches; a hand-ported `patches/` wins; a dir with
  only patches isn't a bundle yet) tested on a copy.
- `status` matches the old CLI except that it lists every kernel dir.

## Verified 2026-12-01 (kernel 7.3.6-300.fc45, running)
- `rebuild 7.3.6-300.fc45.aarch64`: v7.3.6 = 1a0388846 (matches kernel.org). poweroff and lid
  built (lid: pinctrl layouts unchanged since v7.3.3, upstream still lacks the dual-edge errata).
  Both are code-identical to their 7.3.4 builds.
- speaker: stopped at the gate (wsa884x.c, q6apm.c), then ported. Upstream took 0001's V/I change,
  so 0001 is dropped. 0013 was merged with upstream's new `apm_remove()`. The other 11 are
  unchanged. The bundle is built (vanilla == Fedora, W=1 clean). The live tree passes the
  installer's checks. Not installed or booted yet (see the speaker README).
- camera: stopped at the gate (camss.c, camss-vfe.c), then ported: all 5 patches are unchanged
  after the rebase. **The overlay had to change:** 7.3's base DT has its own camcc node, which
  made the old overlay module refuse to load on every 7.3 kernel. The overlay now uses the base
  tree's `&camcc`, which matches the old node property for property. The bundle is built (vanilla
  == Fedora, W=1 clean). Not tested on the hardware yet: run `sudo fixes/camera/install/camera-test.sh` first.
- Each kernel dir also has its `vanilla/` reference sources, the same file set as the older bundles.

- 2026-12-01, later: **erratic keyboard on 7.3.6.** The keyboard, touchpad and 0B05:4543
  i2c-hid lines fired 400-1700 interrupts/s while idle. Stable 7.3.5+ gave Purwa's PDC its own
  compatible (13ca1c0b7d8a) without the driver change (086eac130a94) that resets that PDC from
  the firmware's latching secondary mode to pass-through, so latched GPIO interrupts never
  clear. 7.3.7 is the same. New fix `pdc`: a module that does that reset (see `fixes/pdc`).
  Loaded by hand, the storm stopped (0/s, 1.2M -> 1 incomplete reports).
- 2026-12-01, evening: **speakers drop out, come back later.** The first sound after a pause
  sometimes leaves both WSA884x amps UNATTACHED on the speaker SoundWire bus (`SWR bus clsh
  detected`, parity errors). The speaker service then mutes, and once its PipeWire profile
  restart failed and left only "Dummy Output". Three drop-outs in 7.5 h on 7.3.6. Clashes show up
  in 12 of 14 stock 7.3.4 boots as well, so the speaker patches aren't the cause. Cause: the qcom
  SoundWire controller gates its clock while its IRQ thread is still running (fixed upstream:
  6c067677192f, not in 7.3.7 or Fedora yet). New fix `soundwire`: Fedora's soundwire-qcom with
  that patch, built for 7.3.6 and 7.3.4 (vanilla == Fedora, W=1 clean, only the two runtime-PM
  functions change). Enabled and booted 2026-12-02 01:50: `loaded: patched`, amps `Attached`.
  **It doesn't fix the drop-outs:** in the next boot (patched module loaded) the speaker bus
  clashed at the login sound and at the logout sound, and the amps detached again. Every clash
  so far is at a clock-stop exit. Next: a boot with the speaker bus kept out of clock stop (see
  `fixes/soundwire`).
- 2026-12-02: **"no audio device detected".** The amp drop-out above happened at the logout
  sound. spkr-vi-feedback then switched the card profile off for its 5 s restart, and the
  reboot killed it inside those 5 s. WirePlumber saved `off` as the card's profile and restored
  it at every login (`~/.local/state/wireplumber/default-profile`), so there were no outputs,
  only "Dummy Output". `disable` / `enable` don't touch it. Fixed by hand (`pactl
  set-card-profile alsa_card.platform-sound "HiFi (HDMI2, Headset, Mic, Speaker)"`). The
  service now keeps the profile to restore in `/var/lib/spkr-vi-feedback/profile-off` until
  it's back: after the 5 s, on stop, from its main loop (after a reboot), and in `uninstall.sh`.
- 2026-12-02: **Shut Down still restarts.** With the PSCI module loaded, all 4 power-offs came
  back on 18-21 s later, as fast as a reboot. So `poweroff` alone doesn't fix it. New lead: the
  EC is never told about S5. Windows sends `ECCW(0x02, 0x86, 0)` + `ECCW(0x02, 0x87, 5)` through
  `\_SB.FECI._DSM` fn 0x15 before S4/S5, and the OS-up pair at boot. New
  `zenbook-a14-ec-power.service` in `ec` sends the same: OS-up at boot, S5 only while powering off
  (not on reboots). Checked offline (dry run, job detection). Installed 2026-12-02 02:30: the EC
  accepted the OS-up pair (both ECCW ok). At 02:32 it still restarted. **At 12:34, with the
  charger unplugged, Shut Down stayed off** (PSCI module + EC S5 notice). So the charger is the
  likely trigger. Open: does it restart with the charger plugged in, and are the PSCI module and
  the EC notice needed on battery (`fixes/poweroff`, one Shut Down each).
  `fixes/poweroff/install/pon-dump.sh` (read-only) showed that this Gen3 PMIC doesn't keep its
  PS_HOLD reset type or power-on reasons at the Gen2 offsets.
- 2026-12-02: **Fn+F4 keyboard backlight did nothing** after the power cycles. `asus-fnkeys` never
  sent `5a d0 8f 01`, which the EC sleep hook sends before each level. It does now (`fixes/fnkeys`).
  Verified: the light works, also on a cold boot after a power-off.
- 2026-12-02: **Deep sleep re-checked on 7.3.6:** three lid-close suspends this boot (41, 460,
  248 s) all reached aosd 90 % / cxsd 91-92 % / ddr 93 % and woke on the lid. Sleep draw ~0.23 W
  (± 0.15 W, from a 4-min sleep; 7.3.4 measured 0.21 W over 2.4 h). Awake idle was 5.8-6.0 W:
  **there was no cpufreq at all**, because nothing loads `scmi-cpufreq` (`fixes/cpufreq`).
  Loading it brought idle to ~4.9-5.2 W. Also found: reading the battery gauge more often than
  every ~1.5 s freezes it (battmgr firmware), which can corrupt the EC hook's "W average" line.
- 2026-12-08: **external 4K monitor capped at 60 Hz** (AORUS FO32U2P on USB-C; 120 Hz on
  Windows). msm drops the EDID's 4K@100+ modes: the DPU needs pixel clock x 1.05 / 2 <= 575 MHz
  (the MDP clock's top OPP) and the DP link HBR3 x 4 fits <= 1080 MHz at 8 bpc. The EDID's 4K@120
  is 1188 MHz, KWin's CVT-RB custom mode 1097 MHz. A custom mode with the monitor's own 4K@60
  blanking at 1066.56 MHz passes both. Verified at 4K@120: picture, OSD 120 Hz, HBR3 x 4, bpp 24
  (`fixes/display`).
- 2026-12-08: **no sound from the speakers since 2026-12-02.** The sink played without errors,
  amps `Attached`, no bus clashes, but `WSA WSA_RX0/RX1 Digital Volume` were 0 (-84 dB). It was
  spkr-vi-feedback's fail-safe mute from the 02:03 drop-out above: the reboot came before it
  could unmute, and speaker protection was uninstalled afterwards, so nothing unmuted again. Its
  saved volume (81) stayed in `/var/lib/spkr-vi-feedback/volume`, and alsa-state restored the 0
  at every boot. Fixed by hand (both set to 81, the stock ceiling). Now the service puts a mute
  left from an earlier run back when it exits with no protection to run (stock modules after a
  kernel update, no V/I link, no SP topology: the kernel's ceiling is in place). `uninstall.sh`
  does the same if the stock ceiling is loaded, otherwise it prints the commands for after the
  reboot. `status` shows the WSA digital volume and warns about a mute with no protection running.

## Verified 2026-12-15 (kernel 7.3.8-300.fc45, running)
- Before the update every fix was disabled (`sudo zenbook-a14 disable`), then `dnf upgrade`
  installed kernel and kernel-devel 7.3.8-300.fc45. The first 7.3.8 boot ran stock: the i2c-hid
  interrupt storm was back (3074/s idle) and there was no cpufreq.
- `rebuild 7.3.8-300.fc45.aarch64`: v7.3.8 = 5c9866169944 (matches kernel.org).
  - pdc, poweroff, lid: built, each code-identical to its 7.3.6 build. pdc is still needed:
    `purwa.dtsi` has `qcom,x1p42100-pdc` and `qcom-pdc.c` still doesn't handle it. lid: the
    pinctrl files are the same blobs as in v7.3.3, and there's still no dual-edge errata flag.
  - soundwire: **not needed.** v7.3.8 has 6c067677192f (`disable_irq()` before the hclk gate in
    `swrm_runtime_suspend()`), and Fedora's 7.3.8 `soundwire-qcom` is code-identical to a vanilla
    v7.3.8 build. The patched module is still built for 7.3.4 and 7.3.6.
  - speaker: stopped at the gate (`q6apm-dai.c`, `audioreach.c`, `topology.c`, `x1e80100.c`), then
    ported. All 13 patches rebase with identical diffs (`git range-diff`), and none of upstream's
    four changes touch code the patches change. The bundle is built (vanilla == Fedora, W=1 clean),
    and the live tree passes the installer's checks. Not installed (see the speaker README).
  - camera: passed the gate. Every camera source is byte-identical in v7.3.6 and v7.3.8. The bundle is
    built (vanilla == Fedora, W=1 clean). All 12 external labels of the overlay resolve in the live tree,
    and none of the nodes it adds exist yet. Not tested on the hardware yet.

## Not covered
- Installing speaker/camera for a kernel that isn't running. Their scripts check the live device
  tree, so they only run on the target kernel.
- Automatic rebuilds on `dnf upgrade` (DKMS / kernel-install hook): not done; run `rebuild` yourself.
