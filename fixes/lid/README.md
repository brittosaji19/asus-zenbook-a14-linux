# Zenbook A14 lid switch on kernel 7.3 (internal display stays on / no suspend on lid close)

> Managed by `../../zenbook-a14` (enable / disable / rebuild for a new kernel); see `../../README.md`.

## Symptom
Since kernel 7.3.3 (first booted 2026-11-14), closing the lid does nothing while awake:
- docked (DP-1 attached): KWin never disables eDP-1
- undocked: logind never suspends

`journalctl -t systemd-logind | grep Lid` shows plenty of runtime "Lid closed" on 7.2.15
and none on 7.3.3 (only "Lid opened" when waking from suspend).

## Root cause
- Lid = gpio-keys `switch-lid`, TLMM gpio92, GPIO_ACTIVE_LOW, IRQ_TYPE_EDGE_BOTH (irq 130 "lid").
- 7.2: `pinctrl-x1e80100.c` had `.nwakeirq_map = 0` ("TODO: Enabling PDC currently breaks GPIO
  interrupts"), so TLMM handled the edge natively (dual-edge capable).
- 7.3 (mainline 77fbc756d9cb): PDC wake map enabled, gpio92 -> PDC 138. The PDC only delivers ONE
  edge of a dual-edge IRQ. Measured: the lid IRQ counter increments only when the lid opens
  (rising); close never interrupts, so gpio-keys never reports SW_LID=1.
- Known fix (not upstream as of 2026-11-17, not in Fedora 7.3.3): `.wakeirq_dual_edge_errata = true`
  in pinctrl-x1e80100.c (omarchy-pkgs PR #1637 / #2342, tested on Zenbook 14 UX3480QA). pinctrl-msm
  then emulates dual edge by re-arming the opposite edge on the PDC after each interrupt.

## Workaround here
`module/zenbook_lid_fix.ko` does the same at runtime (pinctrl-x1e80100 is built in): it gives the
TLMM a copy of its soc data with the errata flag set, then re-applies EDGE_BOTH to the lid IRQ.
Private struct layouts are from v7.3.3; validated before any write (refuses to load otherwise,
and exits with "not needed" once a kernel sets the flag itself).

- test (this boot only): `sudo install/lid-test.sh` loads `kernels/<running kernel>/zenbook_lid_fix.ko`
  (log: install/lid-test.log)
- enable at boot (every installed kernel it is built for): `sudo ../../zenbook-a14 enable lid`
- undo: `sudo ../../zenbook-a14 disable lid` (or `sudo rmmod zenbook_lid_fix`)
- after a kernel update: `../../zenbook-a14 rebuild <kernel> lid` builds `kernels/<kernel>/`. It first
  checks the pinctrl sources against `module/LAYOUT-SOURCES` and stops if the copied struct layouts
  may have changed, or writes `kernels/<kernel>/NOT-NEEDED` if upstream sets the errata flag. Drop
  all this once Fedora ships the errata flag.
- Fallback without the module: boot 7.2.15 (still installed).

## 7.3.4 (2026-11-19)
Rebuilt for 7.3.4-300.fc45 (`kernels/7.3.4-300.fc45.aarch64/`). Stable v7.3.3 and v7.3.4
`pinctrl-msm.[ch]` and `pinctrl-x1e80100.c` are byte-identical, so the copied layouts still hold
and 7.3.4 still lacks the errata flag.

## Status
- [x] diagnosis (IRQ fires on open only; 7.2 vs 7.3 source diff)
- [x] module built for 7.3.3-300.fc45 (2026-11-17; same 7.3.3 source/config as -200.fc44, only toolchain differs, so layouts unchanged)
- [ ] test: logind "Lid closed" while awake, eDP-1 turns off when docked
- [ ] suspend with lid closed -> open wakes (gpio-keys switches to rising-only for wake, then back)
- [ ] enabled at boot
