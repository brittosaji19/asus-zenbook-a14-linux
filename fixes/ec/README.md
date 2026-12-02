# Zenbook A14: fan and keyboard backlight stay on while suspended

> Managed by `../../zenbook-a14` (enable / disable / rebuild for a new kernel); see `../../README.md`.

## Symptom
Suspend (lid, power menu, `systemctl suspend`) turns the screen off, but the fan keeps
spinning and the keyboard backlight stays lit, so it looks as if the laptop never slept.

## What the kernel actually does (journal, 2026-11-19 21:31 and 21:32)
`PM: suspend entry (deep)`, CPUs 1-7 offlined, PSCI SYSTEM_SUSPEND, `PM: suspend exit` with
no errors. So suspend itself works. `mem_sleep` is `s2idle [deep]` by kernel default (PSCI
advertises SYSTEM_SUSPEND). This is not ACPI S3: Snapdragon X has no S3, and Windows only uses
Modern Standby.

But qcom_stats shows `aosd`, `cxsd` and `ddr` at **0 entries since boot**, including those two
deep suspends. The SoC never reaches whole-SoC sleep, CX rail collapse or DDR self-refresh.
That is kernel/driver-side (RPMh votes held by some driver; other X1 laptops report the same),
and the EC fix below can't change it. It means higher drain while suspended than on Windows.
The unit logs this after every wake, so deep vs s2idle can be compared.
**Investigated in `../socsleep`** (2026-11-21): four providers (two interconnects,
GCC, GPU CC) never reach `sync_state()`, so every bus and DDR stay voted at max even asleep.

## Root cause: the EC is never told anything
Fan and keyboard backlight belong to the ASUS EC: I2C 0x5b on `\_SB.I2C6` = QUP_0_SE_5 @
0xb94000 = **i2c-4** here (next to the ptn3222 at 0x4f). It is not in the device tree, so no
Linux driver talks to it. DSDT: BIOS UX3407QA.305, aarch64-laptops/build
`misc/asus-zenbook-a14-ux3407q/dsdt.dsl`.

**1. Sleep notifications** (`\_SB.PEP0._DSM`, each ends in an `\_SB.I2C6.ECCW` mailbox write):

| Windows step | PEP0 fn | EC write | effect measured here |
|---|---|---|---|
| display off | 3 | `ECCW(0x02, 0x81, 0)` | nothing visible |
| Modern Standby entry | 7 | `I2C6._DSM` fn 2: `ECCW(0x02, 0x85, 1)` | nothing visible |
| lowest power entry | 5 | `ECCW(0x02, 0x84, 1)` | **keyboard backlight off** |
| exits | 6, 8, 4 | same with 0/1 swapped | |

None of them touch the fan (3300 rpm throughout, ec-test.log 21:52).

**2. CPU temperature → fan.** Windows calls `\_SB.FECI._DSM` fn 1 "Temp to EC", which does
`ECWB(0xC6, 0x00, °C)`. The EC runs the fan from that value. Under Linux nobody writes it, so
it keeps the boot value: **75 °C** while the real CPU/GPU max was 40 °C and the EC's own
thermistors read 38-40 °C. That gives ~3300 rpm awake and asleep.

Wire format: ECRB/ECWB = write `[10 page reg]`, then `[11]`+read 1 byte or `[11 val]`.
ECCW = wait C4:30==0, C4:31=sub, C4:32=val, C4:30=cmd, wait C4:30==0. Fan speed (`SFAN`):
C6:18 | C6:19<<8, running = C6:10 bit 7. Keyboard backlight: HID feature report 0x5a on
0B05:0220 (`5a d0 8f 01`, `5a ba c5 c4 <0-3>`). Fedora's aarch64 kernel has no
`CONFIG_HID_ASUS`, so nothing drives it (Fn+F4 does nothing either).

## Fix (userspace, survives kernel updates)
`zenbook-a14-ec` (python, no dependencies) replays exactly those DSDT accesses via `/dev/i2c-4`.
`--dry-run` prints every transfer without sending it.
- `zenbook-a14-ec-temp.service`: writes the hottest cpu*/gpuss* thermal zone to C6:00 every
  2 s, like Windows. On stop or crash it writes 75 back, so the fan falls back to running
  rather than being starved. It pauses while the sleep hook's flag is set, but only for 60 s
  of CLOCK_MONOTONIC (which stops while suspended): an older flag means the post hook never ran,
  so it logs that and pushes again.
- `zenbook-a14-ec-sleep.service` (`Before=sleep.target`, `StopWhenUnneeded=yes`,
  `WantedBy=sleep.target`, see "Failed suspends" below):
  - before suspend: pauses the temp service, keyboard backlight off, hands the EC the idle
    temperature capped at **38 °C** (nothing updates it while asleep), then display off, standby
    and lowest-power entry. The cap is needed because the fan's lowest step (~2980 rpm) has
    hysteresis: a running fan stops at ≤40 °C, but at 41-44 °C (normal idle here) it keeps going,
    and it did all night. The cap costs no protection: the CPUs are off while suspended, and a
    frozen value can't restart a stopped fan anyway (that needs ~70 °C).
  - after wake: the reverse, real temperature again, restores the backlight level (`kbd N`,
    default 3), and logs sleep time, battery W, and SoC sleep-state entries.

Both are systemd units, not system-sleep hooks: SELinux is enforcing and hooks run confined.

## Failed suspends (2026-11-24/25)
"Sometimes the fan stays on and it's warm": the laptop never slept. Every suspend failed with
`xhci-hcd.N.auto: PM: failed to suspend async: error -22` (a dead USB-C xHCI, fixed in
`../socsleep`), and PowerDevil retried every ~11 s with the lid closed (2277 tries 14:06-02:16).
On top of that the sleep unit, then `WantedBy=suspend.target`, stayed **active until shutdown**
after the first failure: suspend.target's job failed, the target never became active, so
StopWhenUnneeded= was never checked again and `hook post` never ran. 12 h with the temp daemon
paused (EC holding 38 °C while the laptop was in use), keyboard backlight off. Now
`WantedBy=sleep.target`, which is reached before and stopped after every attempt, and the daemon
ignores a stale flag. `zenbook-a14 enable ec` uses `systemctl reenable` to drop the old links.

## Shut Down restarts the laptop: the EC is never told about S5 (2026-12-02, untested)
Shut Down came back on by itself every time: the next kernel started 18-21 s after
`poweroff.target`, as fast as a reboot, even with `../poweroff`'s PSCI module loaded (4 times
on 2026-12-02). The DSDT has no `_PTS`/`_S5`. Windows-on-ARM tells the EC through
`\_SB.FECI._DSM` (UUID 8b1eee2f-491a-43aa-8082-783b867ead37, the device whose fn 1 is "Temp to
EC"), fn 0x15 "Send EC enable/disable functionalities":

| fn 0x15 arg | EC writes, in order | other state | when |
|---|---|---|---|
| 1 | `ECCW(0x02, 0x87, 0)`, `ECCW(0x02, 0x86, 1)` | FNHB=0, S4RE=1, ECRD=1 | OS up. `I2C6._REG` also sends `0x86=1` at every boot |
| 0 | `ECCW(0x02, 0x86, 0)`, `ECCW(0x02, 0x87, 5)` | FNHB=1 ("fan hibernate"), S4RE=2, ECRD=0, `PMGK.OEMN(0x10)` (only reads the charger state) | before S4/S5 |

Linux never sent either, so the EC sees power drop without an S5 notice. That is the likely
reason it turns the laptop back on. 0x87 reads as the power state (0 = S0, 5 = S5) and 0x86
as "EC functionalities" (1 = OS running).

Fix: `zenbook-a14-ec-power.service` (part of `enable ec`). Its start runs `zenbook-a14-ec
os-up` (fn 0x15(1), every boot, before the temperature service). Its stop runs `os-down
--if-poweroff`: fn 0x15(0), but only while systemd has a `poweroff.target` job queued, so a
reboot or a stop of the unit sends nothing. The unit stops after the temperature service (whose
stop writes 75 °C), so the S5 notice is the last thing the EC hears. Checked offline: the dry run
gives the DSDT's order and bytes. `powering_off()` is true for a queued `poweroff.target` and
false for `reboot.target` or no job.

Test: `sudo zenbook-a14 enable ec`, then Shut Down. It should stay off; press the power button,
then `journalctl -b -1 -t zenbook-a14-ec | tail -3` should show `EC ecfunc=0` /
`EC powerstate=5 ... ok`. Try with the charger plugged in and unplugged. If it stays off, repeat
once with `sudo zenbook-a14 disable poweroff`, to see whether the PSCI module is still needed.

Results (2026-12-02): both test shutdowns sent the S5 pair (`ecfunc=0`, `powerstate=5`, ok).
02:32 restarted (charger most likely in). 12:34 **stayed off** with the charger unplugged. So
the charger looks like the trigger, and this notice alone doesn't stop a restart. Whether it's
needed for the on-battery case is open: a Shut Down on battery with this unit disabled
(`systemctl disable --now zenbook-a14-ec-power.service`) would tell. The unit stays for now,
since it only sends what Windows sends. See `../poweroff`.

## Steps
1. ~~`sudo install/ec-test.sh`~~ done 2026-11-19 (log: `install/ec-test.log`)
2. ~~`sudo install/fan-test.sh`~~ done 22:00: the real temperature (≈40 °C) stops the fan
   within 4 s (3291 → 2937 → 0 rpm). Writing 75 back did **not** restart it in 20 s. That looks
   like hysteresis (75 keeps a running fan going but doesn't start one), so 75 is not a safe
   "fan on" fallback.
2b. ~~`sudo install/fan-load-test.sh`~~ done 22:12. With real temperatures the EC behaves
   normally: off at idle (≤ ~41 °C), starts at ~70-72 °C, ~3850 rpm at 91-94 °C, then ramps down
   as it cools (still ~2980 rpm at 43 °C 2.5 min after the load). The load stopped early at
   95 °C after 33 s, as designed. The 75 °C value, written once and left, did restart the fan on
   its own, but only within ~10 min (fan-test 22:02 → 2982 rpm at 22:11:50, no reboot). The EC
   follows repeated writes within ~2 s, so the fallback now keeps writing 75 every second until
   the fan spins (max 10 s), and the pre-sleep temperature is written 3×.
3. Enable: `sudo ../../zenbook-a14 enable ec lid`. Then suspend ≥ 10 min on battery and run
   `journalctl -b -t zenbook-a14-ec`.
4. deep vs s2idle: `echo s2idle | sudo tee /sys/power/mem_sleep` (this boot only), suspend
   another ≥ 10 min, and compare the "slept ... W average" and "SoC sleep" lines.
- Undo: `sudo ../../zenbook-a14 disable ec lid`
- Stuck state after manual tests: `sudo ./zenbook-a14-ec standby-exit` / `temp-fallback`, or reboot.

| check | result |
|---|---|
| EC answers at i2c-4/0x5b | yes (BIOS .315) |
| kbd backlight off via EC notification | stage 3 (lowest power entry) |
| HID backlight off/on | works |
| fan reacts to sleep notifications | no (3300 rpm throughout) |
| EC CPU temperature at boot | 75 °C (real 40) |
| fan slows with the real temperature pushed | yes: 0 rpm in 4 s at ~40 °C, idle stays 38-45 °C |
| 75 °C written once restarts a stopped fan | not in 20 s; yes within ~10 min → fallback repeats writes |
| fan start threshold from standstill | ~70-72 °C (68: off, 72: 2331 rpm) |
| fan spins up under real load with real temps | yes: 2331 rpm at 72 °C → 3857 rpm at 91 °C |
| suspend with units (22:24, 35 s): all EC steps ok, wake ok | fan 3015 rpm at entry → hook now waits ≤4 s for 0 rpm, logs fan at wake |
| fan + backlight off while asleep (observed) | yes (2nd suspend, after re-enable); woke with a key press |
| 2026-11-21 13:14-13:23, 3 suspends: hook gave 41-44 °C | fan ~3000 rpm at entry **and at wake**: 41-44 is inside the hysteresis band → sleep value now capped at 38 °C |
| suspend with the 38 °C cap: fan stops at entry, 0 rpm at wake | yes (13:32, 15 s): 2994 rpm → stopped in 1.4 s (die 48, board 40/39/40), 0 rpm at wake |
| lid close suspends (needs the lid fix: `zenbook-a14 enable lid`) | ? |
| lid open wakes | ? |
| deep: W while asleep / aosd,cxsd,ddr | ? / 0 entries (22:24: apss 100%, adsp 95%, cxsd/aosd/ddr 0) |
| s2idle: W while asleep / aosd,cxsd,ddr | ? |
| failed suspend (forced: `../socsleep/install/failed-suspend-test.sh` stage 1): both hook units stop, post hook runs | **yes** (11-25 22:30: `Dependency failed for suspend.target`, both units inactive, post hook ran) |

## Lid
On 7.3 closing the lid never suspends: the PDC only reports lid-open, see `../lid`.
**After every kernel update:** `../../zenbook-a14 rebuild`, then `sudo ../../zenbook-a14 enable`.
rebuild checks the pinctrl layout automatically. The EC parts don't care about the kernel version.
Since 2026-11-19 the sleep hook restores the keyboard backlight level that asus-fnkeys saves
(`/var/lib/asus-fnkeys/kbd-level`, set with Fn+F4), instead of a separate one.

## Caveats
- DSDT is from BIOS .305 and this laptop runs .315; the EC answered exactly as described.
- Prior art: hid-asus-ec / asus-zenbook-a14-ec (sppidy/linux), asus-glymur-ec (linux-msm, X2
  Zenbook), biemster/zenbook-a14-ubuntu-fixes (fan curve workaround), linux-msm/laptops-kernel#3.
