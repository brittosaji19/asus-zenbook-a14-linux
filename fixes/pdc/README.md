# pdc: erratic keyboard on 7.3.5+ (GPIO interrupt storm, PDC left in secondary mode)

> Managed by `../../zenbook-a14` (enable / disable / rebuild for a new kernel); see `../../README.md`.

## Symptom
On 7.3.6-300.fc45 the keyboard behaves erratically. From boot, every i2c-hid GPIO interrupt fires
constantly with nothing touched (measured 2026-12-01, idle):

| GPIO (level low) | device | interrupts/s |
|---|---|---|
| 67 | keyboard@15, i2c@a80000 (0B05:0220) | 413 |
| 3 | touchpad@15, i2c@b80000 (093A:3011) | 735 |
| 95 | hdtl@17, i2c@b90000 (0B05:4543) | 1663 |

Each interrupt is an i2c-hid read. The 0B05:4543 reads fail with `i2c_hid_get_input: incomplete
report (14/12806)`: 600k to 1.2M of them per 7.3.6 boot, none on the last 7.3.4 boot. The lid
(edge, GPIO 92) had not fired, so it showed nothing. It started on the first 7.3.6 boot, before any
of this tree's modules were built for 7.3.6.

## Cause
The PDC (wakeup interrupt controller, every TLMM wake GPIO goes through it) has a pass-through
mode and a secondary mode that latches GPIO interrupts. The Windows firmware leaves it in secondary
mode. qcom-pdc resets it to pass-through with a secure IO write (`qcom_scm_io_writel(0xb2045e8,
0)`) at probe, but only for `qcom,x1e80100-pdc`. If that write fails it handles secondary mode
instead (latch clear on ack/eoi).

Mainline changed Purwa (X1P42100) in one series, committed 2026-09-04:
- `086eac130a94` irqchip/qcom-pdc: Add purwa compatible for PDC secondary mode: the pass-through
  reset also for `qcom,x1p42100-pdc`. The X1E register-bug remap stays X1E only, as X1P42100 has
  it fixed in silicon. **No Fixes: tag.**
- `13ca1c0b7d8a` arm64: dts: qcom: purwa: Drop the Hamoa workaround for PDC: Purwa's PDC gets
  `"qcom,x1p42100-pdc", "qcom,pdc"`. **Fixes: f08edb529916**, so stable took it.

7.3.5, 7.3.6, 7.3.7 and 7.3.8 have the DT commit without the driver one. qcom-pdc skips the reset and
assumes pass-through mode, but the PDC is still in secondary mode, so nothing clears a latch: a GPIO
interrupt that fired once fires forever. Fedora's 7.3.4 and 7.3.6 DTBs for this laptop differ only
in that compatible and an unrelated `gpio-reserved-ranges` entry (GPIO 65, EC reset).

## Fix
`module/zenbook_pdc_fix.c` makes 086eac130a94's write at load time. qcom-pdc has already set
up every line for pass-through mode (types, enables, no remap), so the hardware then matches the
driver. It refuses to load (and changes nothing) unless the machine is an X1P42100 whose PDC has
the `qcom,x1p42100-pdc` compatible. On a kernel that has 086eac130a94 the write is a harmless
repeat. Unloading does not switch the mode back; a reboot does.

`zenbook-a14 rebuild` builds it only when the kernel's `purwa.dtsi` has `qcom,x1p42100-pdc` and
its `qcom-pdc.c` doesn't handle that compatible. Otherwise it writes `kernels/<kernel>/NOT-NEEDED`.
That's needed because a module that fails to load from modules-load.d would leave
systemd-modules-load failed at every boot of that kernel.

| kernel | |
|---|---|
| 7.3.8-300.fc45 | built (2026-12-15; same code as the 7.3.6 build) |
| 7.3.6-300.fc45 | built |
| 7.3.4-300.fc45 | not needed (DT uses the X1E80100 compatible) |

Loaded from `/etc/modules-load.d/zenbook-pdc-fix.conf`, so the storm runs for the few seconds
before systemd-modules-load, then stops. (The initramfs has the conf but not the module, so it logs
`Failed to find module 'zenbook_pdc_fix'` there, as it does for lid. That isn't an error.)

## Verified (7.3.6-300.fc45, 2026-12-01)
Loaded by hand at 721.8 s: `PDC set to pass-through mode`. All three lines went to 0/s idle, and
the incomplete reports went from 1,199,685 before to 1 after (the read in flight at 721.8 s). The
module builds W=1 clean. The CLI build has the same code as the one loaded by hand.

Not yet checked on 7.3.6 with this module:
- Lid close/open and suspend/wake. The lid fix (`../lid`) and socsleep (`../socsleep`) were
  developed on 7.3.3/7.3.4, where Purwa also got the X1E register-bug remap of the PDC
  enable bits. Upstream says Purwa doesn't need it, so those kernels wrote PDC enables to shifted
  banks. 7.3.6 no longer does. The odd wake sources socsleep works around may come from that.
- Several days of use.

## Drop it
When Fedora ships a 7.3.y with 086eac130a94, or 7.4, rebuild marks the kernel NOT-NEEDED. Once
no installed kernel needs it: `sudo zenbook-a14 disable pdc`.
