# Zenbook A14: Shut Down restarts the laptop

> Managed by `../../zenbook-a14` (enable / disable / rebuild for a new kernel); see `../../README.md`.

## Symptom
Shut Down (systemctl poweroff) restarts the machine. Every power-off in the journal
(Nov 5 02:40, Nov 5 02:43, Nov 10 02:59) is a clean shutdown ("Reached target
poweroff.target", "System is powering down"), followed by a new boot 63 s later. A normal
reboot also takes 63 s, so the restart happens right away, not after a hang and a
watchdog timeout (the sbsa-gwdt reset would take minutes). The Nov 3 hibernate attempt
that "just rebooted" was probably the same thing.

## How power-off works on this kernel (7.2 source)
- arm64 `efi_poweroff_required()` returns true when UEFI runtime services are on
  (arch/arm64/kernel/efi.c). They are on here, so power-off first calls
  UEFI `ResetSystem(EfiResetShutdown)` (sys-off prio FIRMWARE+1).
- If that returns, it falls back to PSCI `SYSTEM_OFF` (legacy `pm_power_off`).
- Correction: the first attempt assumed arm64 skipped UEFI. That was wrong. The
  zenbook_efi_poweroff module duplicated the existing handler and failed with EBUSY. It was removed.

## Open question: firmware path or charger?
1. **Charger test:** unplug the charger and shut down. If it stays off, the laptop really
   powers off and the charger (USB-C/PD event to the PMIC) turns it back on.
2. **PSCI test:** `sudo install/poweroff-test.sh` loads `zenbook_psci_poweroff.ko` for
   this boot only. It calls PSCI SYSTEM_OFF directly at prio FIRMWARE+3, skipping UEFI.
   Shut down with the charger plugged in. Hibernation is left untouched.
3. Does Windows stay off when shut down with the charger plugged in?

| test | result |
|---|---|
| stock, charger in | restarts (3/3) |
| stock, charger out | ? |
| PSCI direct (this module loaded), 2026-12-02, 4 power-offs | **restarts every time**: next kernel 18-21 s after `poweroff.target`, as fast as a reboot (no button press) |
| PSCI direct, charger out | probably restarts too (charger unplugged right after the last one; its state at the time isn't logged) |
| PSCI + EC told about S5 (`../ec`), 02:32 | restarted (charger state not logged; most likely in) |
| PSCI + EC told about S5, **charger unplugged**, 12:34 | **stayed off** (next boot 30 s later, from the power button) |
| PSCI + EC S5, charger plugged in | ? (expected: restarts, if the charger is the trigger) |
| charger unplugged, without the PSCI module | ? |
| charger unplugged, without the EC power unit | ? |

**2026-12-02: this module is not enough.** With it loaded the laptop still came back on after
every Shut Down. The new lead is the EC. Windows calls `\_SB.FECI._DSM` fn 0x15 with 0 before
S4/S5, which sends the EC `ECCW(0x02, 0x86, 0)` + `ECCW(0x02, 0x87, 5)`, and Linux sent nothing.
That is now `zenbook-a14-ec-power.service` in `../ec` (README there). Test it first with this
module still enabled. If the laptop then stays off, test once more with
`sudo ../../zenbook-a14 disable poweroff`, to see whether the stock UEFI path works too and this
module can go.

**2026-12-02 12:34: it stayed off, on battery.** Same software as the 02:32 restart (PSCI module,
EC told about S5), but with the charger unplugged. So the charger is most likely what turns the
laptop back on. It's open whether either the module or the EC notice is needed at all; the three
open rows above answer that, one Shut Down each. The PMIC's power-on reason would settle it
directly, but on this Gen3 PMIC it isn't at the Gen2 offsets. `install/pon-dump.sh --save`
compared the whole PON_PBS and PON_HLOS blocks before and after the clean power-off. Only
0x812 (af->a7), 0x815 and 0x816 (97->b7) changed: interrupt polarity/enable configuration, not
reasons.

If the screen goes dark but the laptop never turns off, hold the power button 10 s
(the filesystems are already unmounted by then).

- Test (this boot only): `sudo install/poweroff-test.sh` loads `kernels/<running kernel>/zenbook_psci_poweroff.ko`.
- Enable at boot (only if test 2 works): `sudo ../../zenbook-a14 enable poweroff`
- Undo / clean up: `sudo ../../zenbook-a14 disable poweroff`

## Kernel updates
`kernels/<kernel>/zenbook_psci_poweroff.ko` is built per kernel by `../../zenbook-a14 rebuild <kernel> poweroff`
(from `Makefile` + `zenbook_psci_poweroff.c`, in `~/.cache/zenbook-a14/work/`). Built so far:
7.3.4-300.fc45, 7.3.6-300.fc45.
