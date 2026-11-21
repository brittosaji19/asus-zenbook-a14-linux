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
| PSCI direct, charger in | ? |

If the screen goes dark but the laptop never turns off, hold the power button 10 s
(the filesystems are already unmounted by then).

- Test (this boot only): `sudo install/poweroff-test.sh` loads `kernels/<running kernel>/zenbook_psci_poweroff.ko`.
- Enable at boot (only if test 2 works): `sudo ../../zenbook-a14 enable poweroff`
- Undo / clean up: `sudo ../../zenbook-a14 disable poweroff`

## Kernel updates
`kernels/<kernel>/zenbook_psci_poweroff.ko` is built per kernel by `../../zenbook-a14 rebuild <kernel> poweroff`
(from `Makefile` + `zenbook_psci_poweroff.c`, in `~/.cache/zenbook-a14/work/`). Built so far:
7.3.4-300.fc45.
