# Zenbook A14: no CPU frequency scaling (scmi-cpufreq never loaded)

## Symptom
`/sys/devices/system/cpu/cpufreq/` is empty: no policies, no governor, so the CPUs stay at
whatever performance level the firmware left them at, awake or idle. Found 2026-12-02 on
7.3.6-300.fc45 while checking power draw: idle awake draw was 5.8-6.0 W with the CPU 97 % idle.
Nothing in the log says anything is missing.

## Root cause (source: v7.3.6)
- The SCMI firmware interface is up: `arm-scmi ... SCMI Protocol v2.0 'Qualcomm:'`,
  `scmi-perf-domain scmi_dev.3: Initialized 3 performance domains`. The CPU nodes point their
  `perf` power domain at it (`power-domain-names = "psci", "perf"`).
- The driver that turns that into cpufreq, `scmi-cpufreq`, is `CONFIG_ARM_SCMI_CPUFREQ=m` in
  Fedora and is never loaded:
  - `modinfo scmi-cpufreq` has no `alias:`. Its `MODULE_DEVICE_TABLE(scmi, ...)` produces none,
    because `scripts/mod/file2alias.c` has no handler for scmi tables.
  - The SCMI bus only creates the `cpufreq` device for protocol 0x13 once a driver asking for it
    registers. Before that only the `perf` device (scmi-perf-domain) exists, so there is no uevent
    that could load the module either.
- Unknown whether 7.3.4 or earlier ever had cpufreq: no log line shows it either way.

The `[Firmware Bug]: Failed to add opps_by_lvl at 2956800 for NCC1 - ret:-16` lines at boot come
from the SCMI perf protocol itself and were there before this fix (7.3.4 and 7.3.6, 2 per boot).

## Test (nothing persists; reboot undoes it)
```
sudo modprobe scmi-cpufreq
ls /sys/devices/system/cpu/cpufreq/        # policy0 policy4
```

## Status
| check | result |
|---|---|
| `modprobe scmi-cpufreq` on 7.3.6 (2026-12-02 13:56) | **works**: policy0 (cpu0-3) + policy4 (cpu4-7), 710.4-2956.8 MHz in 11 steps, schedutil, boost 2976 MHz available but off; no kernel warnings |
| idle residency, first ~10 min | cpu0-3: 97 % at 710 MHz; cpu4-7: 92 % at 998 MHz and never below it (a firmware floor? not checked) |
| awake draw, from the battery gauge's 12 mWh steps (sampled every 2.5 s) | 5.76 / 5.91 / 6.01 W before → 5.18 / **4.94 W** after |
| caveats on that comparison | screen brightness went up (431 → 1433 of 2047) before the "after" windows, which would make the saving look smaller; the user was probably more active just before the modprobe, which would make it look bigger |
| suspend / resume with cpufreq loaded; deep sleep (aosd/cxsd/ddr) still reached | ? |
| boot with the fix installed (loaded by systemd-modules-load) | ? |

The battery gauge must not be read more often than every ~2 s: the battmgr firmware answers a
request within ~1.5 s of the previous one with its cached values, and each request restarts that
window, so 1 Hz polling freezes every reading (2026-12-02).

## Fix
`sudo ../../zenbook-a14 enable cpufreq` (kernel independent; part of the default `enable` set).
It writes `/etc/modules-load.d/zenbook-cpufreq.conf` (`scmi-cpufreq`), loads the module now if
no policy exists yet, and fails (removing the file again) if no policy appears.
`zenbook-a14 status` shows the policies and their current speed.

Undo: `sudo zenbook-a14 disable cpufreq` removes the file. The driver stays loaded until reboot.

Once a kernel loads scmi-cpufreq by itself (built in, or a working alias), the file is harmless.
