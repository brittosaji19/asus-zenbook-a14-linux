# soundwire: the speakers drop out and come back later (SoundWire clock-stop race)

> **Status (2026-12-02): the patch here did NOT stop the drop-outs.** With the patched module
> loaded, the speaker bus still clashed at the next stream start, and the amps detached again
> (see "Second boot" below). The upstream patch fixes a real race and is kept, but this machine
> has another cause. Next test: keep the speaker bus out of clock stop for a boot (below).

> Managed by `../../zenbook-a14` (enable / disable / rebuild for a new kernel); see `../../README.md`.

## Symptom
Now and then the speakers stop working, and they come back by themselves some time later. The
first sound after a pause (the speaker SoundWire bus runtime-suspends after 3 s of silence)
sometimes leaves both WSA884x amplifiers detached from the bus:

- Kernel: `qcom-soundwire 6b10000.soundwire: qcom_swrm_irq_handler: SWR bus clsh detected`. Some
  drop-outs also show bursts of `wsa884x-codec sdw:1:0:0217:0204:00:1: Parity error detected` /
  `Test fail for port:2` / `Reached MAX_RETRY on port read` before it.
- `/sys/bus/soundwire/devices/sdw:1:0:0217:0204:00:{0,1}/status` = `UNATTACHED`, and register
  reads are ignored. Opening the speaker PCM then fails with `ASoC error (-61)` (ENODATA, the
  amplifier ignores the command) at `snd_soc_pcm_component_pm_runtime_get()`.
- With speaker protection installed, `spkr-vi-feedback` sees no V/I data, logs `amp 0:
  UNATTACHED`, mutes the speakers (its safety interlock) and switches the PipeWire card profile
  off and on. If the amplifiers are still detached at that point, PipeWire's profile restore fails,
  WirePlumber creates no ALSA sinks at all, and the only output left is "Dummy Output". Without
  speaker protection the speaker sink still fails to open in the same way.

Measured on 2026-12-01 (7.3.6-300.fc45, uptime 7.5 h), three drop-outs:

| bus clash | amps UNATTACHED | muted | back |
|---|---|---|---|
| 137.0 s | 138.6 s | 140.2 s | 147.0 s (next stream) |
| 7592.4 s | 7594.0 s | 7595.6 s | 8780.2 s (20 min later, next stream) |
| 8886.9 s (with parity errors) | 8888.4 s | 8890.0 s | not until reboot. The profile restore at 8895 s hit another clash, so no sinks were left |

Each clash came less than 0.5 s before a speaker stream started, i.e. at a clock-stop exit. It
isn't caused by this tree's speaker patches. Stock audio (no speaker protection) showed it too:
there were bus clashes in 12 of the 14 7.3.4 boots and all 5 7.3.6 boots still in the journal,
and two stock 7.3.4 boots had the same `-61` playback-open failures. The speaker service's
comment ("some playback starts leave the amplifiers ... UNATTACHED") shows the same thing was
seen on 7.2.15 already.

## Cause
Upstream found and fixed it (mainline `6c067677192f`, "soundwire: qcom: disable the interrupt
before gating the clock", in the soundwire-7.4-fixes pull of 2026-11-28, `Fixes: 74e79da9fd46`):

> swrm_runtime_suspend() gates hclk straight after the ClockStopNow broadcast, while the
> interrupt thread that completed it is still clearing the status and CLK_STOP_FINISHED is about
> to fire. Both touch registers with the clock going away; on x1e80100 and glymur hclk is the
> SoundWire clock itself. The next clock-stop exit then fails at random (bus clash, parity
> errors, AUTO_ENUM_FAILED) and one side of the speakers stays detached until reboot.

The fix masks the controller interrupt (`disable_irq()`, which also waits for a running handler)
before `clk_disable_unprepare(hclk)` in `swrm_runtime_suspend()`, and unmasks it right after
`clk_prepare_enable(hclk)` in `swrm_runtime_resume()`. Stable v7.3.7 doesn't have it. v7.3.8
does, and so does Fedora's 7.3.8-300.fc45: its `soundwire-qcom` is code-identical to a vanilla
v7.3.8 build (checked 2026-12-15).

## Fix
`kernels/<kernel>/modules/soundwire-qcom.ko` is Fedora's `soundwire-qcom` built from the
matching stable tag with that one patch (`patches/0001-*`, re-exported against v7.3.6: the same
two lines, offsets moved, upstream author and message kept). `enable` installs it in
`/lib/modules/<kernel>/updates/zenbook-swr/` for every installed kernel it's built for. The
sound card holds the module, so it takes over at the next boot. If an initramfs carries
`soundwire-qcom`, enable/disable regenerate that initramfs (today's don't).

`rebuild` checks the following before it builds:
- the kernel's `qcom.c` already masks the IRQ before gating hclk → `NOT-NEEDED` (nothing installed)
- `qcom.c` must be the blob the patch was made for (`index` line; v7.3.4 and v7.3.6 are both
  `55678a3`), otherwise it stops and saves the upstream diff for a port by hand
- the unpatched build must be code-identical to Fedora's `soundwire-qcom.ko` before the patched
  one is written

`zenbook-a14 status` shows whether the running module is the patched one, the amplifiers' bus
status, and the number of bus clashes this boot.

| kernel | BASE | |
|---|---|---|
| 7.3.8-300.fc45 | – | `NOT-NEEDED` (2026-12-15: v7.3.8 has 6c067677192f) |
| 7.3.6-300.fc45 | v7.3.6 | built 2026-12-01 |
| 7.3.4-300.fc45 | v7.3.6 (`qcom.c` identical in v7.3.4) | built 2026-12-01 |

## Verified (2026-12-01)
- 7.3.6 and 7.3.4: the vanilla builds' code is identical to Fedora's modules. The patched build is
  W=1 clean, with the right vermagic.
- Disassembly, patched vs vanilla: only `swrm_runtime_suspend` (+1 call, `disable_irq`) and
  `swrm_runtime_resume` (+`enable_irq`, which the compiler duplicated into both clock-stop
  branches) changed. Two other functions differ only in alignment `nop`s.
- The IRQ stays balanced: `ctrl->irq` isn't enabled or disabled anywhere else in v7.3.6, and a
  suspend that fails returns before the new `disable_irq()`, so its resume never runs.
- A full `rebuild 7.3.6-300.fc45.aarch64` reproduces every other bundle byte for byte.

First boot (2026-12-02 01:50, 7.3.6, enabled with `zenbook-a14 enable soundwire`): `status`
shows `loaded: patched` (build-id), both amps `Attached`, and the speaker service gets V/I data.
There was one clash at 24.6 s on the headset bus (`6ad0000`, WCD9380 parity error) and none on
the speaker bus. That bus also clashed on stock boots (145 s and 25493 s on 12-01).

Second boot (2026-12-02 02:01-02:03, patched module still installed and loaded; nothing was
changed between the boots): the speaker bus (`6b10000`) clashed at 26.5 s (KDE login splash)
and at 92.1 s, one second after Shut Down was clicked (`LogoutPrompt` 02:03:17), i.e. at the
logout sound. At 92 s both amps went UNATTACHED and spkr-vi-feedback muted and began its
profile-off restart. The machine rebooted inside those 5 s, which left the card profile off for
good (fixed in `../speaker/install/spkr-vi-feedback.sh`, see the main README). **So the patch
doesn't prevent the failure here.** Every clash so far is at the first stream after the bus
idled, i.e. at a clock-stop exit.

Next test, this boot only, as root:
`echo on > /sys/bus/platform/devices/6b10000.soundwire/power/control` keeps the speaker bus out
of clock stop (`auto` restores it; a reboot does too). Use the laptop normally: login and logout
sounds, notifications, video. If there are no `bus clsh` on 6b10000 and no UNATTACHED amps,
clock-stop exit is confirmed as the trigger. Measure the cost too: idle W, and aosd/cxsd
residency in suspend (the controller has no system-sleep callbacks, so a pinned bus keeps its
clocks on in suspend as well).
- the speaker service's profile-restart recovery (spkr-vi-feedback) is unchanged. It should not
  trigger any more. If it does, the amps were lost for some other reason

## Drop it
When Fedora ships a kernel with 6c067677192f (7.4, or a 7.3.y that picks it up through its Fixes:
tag), `rebuild` marks that kernel `NOT-NEEDED`. 7.3.8-300.fc45 is the first. Once no installed kernel needs it:
`sudo zenbook-a14 disable soundwire`.
