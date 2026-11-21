# Zenbook A14: the SoC never reaches deep sleep (aosd / cxsd / ddr)

## Symptom
Suspend works (`PM: suspend entry (deep)`, PSCI SYSTEM_SUSPEND, clean resume), and since the
EC fix the fan and keyboard backlight go off. But `qcom_stats` shows **0 entries since boot**
for `aosd` (whole-SoC sleep), `cxsd` (CX rail collapse) and `ddr` (DDR self-refresh), in
every suspend logged by `zenbook-a14-ec` (2026-11-19 and 2026-11-21, 11 s to 231 s). Only
`apss` (the CPU subsystem, 100 %) and `adsp` reach their sleep states. So the SoC stays in
a shallow state while "asleep" and drains more than it should.

## Root cause (found 2026-11-21, kernel 7.3.4-300.fc45)
Four resource providers never get their `sync_state()` callback, because a consumer described
in the device tree never binds a driver (`/sys/devices/.../state_synced` = 0, devlink status
`available`):

| provider | held by | why the consumer never binds |
|---|---|---|
| `1700000.interconnect` (aggre2 NoC) | `1dfa000.crypto` | Fedora builds without `CONFIG_CRYPTO_DEV_QCE`: no driver at all |
| `interconnect-1` (mc_virt: DDR) | `1dfa000.crypto` | same |
| `100000.clock-controller` (GCC) | `3d6a000.gmu` | msm drives the GMU via `of_find_device_by_node()`; no driver matches `qcom,adreno-gmu`, so fw_devlink waits forever |
| `3d90000.clock-controller` (GPU CC) | `3d6a000.gmu` | same |

Fedora sets `DRIVER_DEFERRED_PROBE_TIMEOUT=-1`, so `fw_devlink_probing_done()` never runs and
the kernel never prints "sync_state() pending due to ...". Nothing in the log shows this.

What that costs (source: v7.3.4):
- **Interconnects:** `icc-rpmh` has no `get_bw`, so `icc_node_add()` gives every node an
  initial floor of `INT_MAX` avg/peak. `qcom_icc_aggregate()` applies that floor to **all
  buckets, including SLEEP**. `icc_sync_state()` only clears it once *every* provider has
  synced (`count < providers_count` → return). Two never sync, so every NoC BCM and DDR
  (MC0/SH0) stays voted at max, awake and asleep. That alone rules out DDR self-refresh, CX
  collapse and AOSS sleep. It probably also costs power while awake (DDR at max clock).
- **GCC / GPU CC:** since the genpd sync_state work, a GDSC that was on at boot gets
  `stay_on` until its provider's `sync_state()` (`genpd_set_stay_on()`, `of_genpd_sync_state()`).
  GCC's GDSCs are subdomains of `cx` (gcc `power-domains = <&rpmhpd 0>`). A boot-on GDSC
  with no consumer is skipped by "Disabling unused power domains" and is never powered off.
  A powered-on rpmhpd domain votes at least its `enable_corner` in the sleep set too, which
  holds CX up.

Ruled out:
- **PCIe:** on 7.3.4 the Wi-Fi link warns `Timeout waiting for L2 entry! LTSSM: 0x11` on every
  suspend, but `dw_pcie_suspend_noirq()` treats that as non-fatal and still stops the link and
  deinits the host, and both controllers re-train on resume (NVMe re-inits too). PCIe is
  powered down.
- **GPU firmware:** the `failed to load gen71500_sqe.fw` errors are from the initramfs (5.9 s).
  It loads from the root fs at 16.2 s ("loaded ... from new location", GMU fw v4.6.4).

## Test (nothing persists; reboot undoes it)
`sudo install/sync-state-test.sh` (log: `install/sync-state-test.log`). Two stages, one
suspend each (≥ 2 min, wake with a key; the script carries on by itself):
1. force `sync_state()` on the two interconnects (`printf 1 > .../state_synced`), check that no
   node is left at INT_MAX, suspend, compare aosd/cxsd/ddr
2. force it on GCC + GPU CC, list the power domains still on, suspend, compare again

It also logs awake idle battery draw and temperature at each stage (baseline 2026-11-21:
3.09 W, 43 °C, discharging).

## Status
| check | result |
|---|---|
| suspend itself (deep, PSCI) | works |
| aosd / cxsd / ddr entries, stock | 0 / 0 / 0 (every suspend so far) |
| providers stuck before sync_state | 4: aggre2 NoC, mc_virt, GCC, GPU CC (see table) |
| after stage 1 (interconnects synced): aosd / cxsd / ddr | 0 / 0 / **+533, 93 % of a 31 s sleep** (DDR self-refresh works) |
| DDR clock before stage 1 | 4224 MHz (max) for ~13 500 of ~13 600 s since boot |
| after stage 2 (GCC + GPU CC synced): aosd / cxsd / ddr | **+1 / +1 / +1 per suspend**, but every suspend wakes in < 1 s (8×) |
| stage 2: what GCC's sync turned off | gcc_ufs_phy, gcc_ufs_mem_phy (no UFS here), gcc_usb20_prim, gcc_usb30_tert (controllers disabled in DT) |
| stage 2 wake source | IRQ 165 = PDC 52 `dp_hs_phy_1` (a400000.usb multiport, port 1), nothing plugged in |
| awake idle W / °C (test run, same session): stock → stage 1 → stage 2 | 5.64 W 43 °C → 5.02 W 42 °C → 3.48 W 42 °C (one 20 s sample each) |
| anything broken after forcing (display, Wi-Fi, USB, GPU) | nothing reported; no new kernel warnings |
| a400000.usb wakeup off (`install/deep-sleep-test.sh`, 17:10) | dp_hs_phy_1 0×, but woke < 1 ms after aosd again: now IRQ 130 **lid** (lid was open) |
| stock long sleeps today, for comparison (no aosd/cxsd/ddr) | 4493 s 0.28 W, 4197 s 2.24 W, 1753 s 0.52 W (gauge is coarse) |
| A: lid open, lid wakeup off (`install/lid-wake-test.sh`, 17:15): stays asleep, key wakes | **yes**: 59 s, aosd 90 % / cxsd 92 % / ddr 93 %, woken by hid-over-i2c (keyboard) |
| B: lid closed, lid wakeup on: stays asleep, opening wakes | **yes**: 82 s, aosd 90 % / cxsd 92 % / ddr 93 %, woken by the lid |
| fix installed (`zenbook-a14 enable socsleep`) + reboot: boot unit forces the 4, nothing else | **yes** (17:24 boot): USB wakeup off at 9.9 s, 4 forced by 10.2 s, none refused |
| long sleep on battery with the fix: W (stock today: 0.28-0.52 W, one 2.24 W outlier) | **8539 s, 0.21 W** (-0.51 Wh), aosd 90 % / cxsd 91 % / ddr 93 %; lid close → sleep, lid open → wake |

## Stage 2's instant wake
Stage 1 slept 31 s without a spurious wake, with CX still up. After stage 2, every suspend
reached cxsd and aosd (+1 each) and woke within a millisecond (aosd 3344 ticks = 0.17 ms). The
wake IRQ is `dp_hs_phy_1`. With no device on the port, dwc3-qcom arms DP and DM for a **rising
edge** ("device connected"; `dwc3_qcom_enable_port_interrupts()`) when the controller's
`power/wakeup` is enabled. The likeliest reading: the eUSB2 line of that port (probably the
USB-A port, behind the ptn3222 repeater on i2c-4) glitches once CX/AOSS collapse, which never
happened before. Test: `sudo install/deep-sleep-test.sh` turns wakeup off for a400000.usb only
(the USB-C controllers keep theirs) and suspends once (≥ 3 min). Cost: a device on that port
can't wake the laptop.

## The lid wake (deep-sleep-test, 17:10)
With USB wakeup off, the next wake < 1 ms after aosd came from the lid (gpio-keys has only the
lid, `wakeup-event-action = EV_ACT_DEASSERTED`: during suspend it is armed for a rising edge
= lid opens). The lid was open, so the line was already high. Both spurious sources so far are
rising-edge wake IRQs on an input that is already high, and they only fire once the SoC
reaches aosd. The lid-closed bounce loop at 17:01-17:03 (PowerDevil re-suspending) only ever
woke on dp_hs_phy_1, never on the lid (line low). Working idea: the PDC reports an edge for an
armed input that's already high when it takes over in AOSS sleep. Workaround: when suspending
with the lid open, turn gpio-keys wakeup off (a lid that's already open can't open again);
leave it on for lid-close suspends. `install/lid-wake-test.sh` tests both.

## Fix
`sudo ../../zenbook-a14 enable socsleep` (kernel independent; part of the default
`enable` set). It installs `zenbook-a14-socsleep` to /usr/local/sbin and two units:
- `zenbook-a14-socsleep.service` (boot, `Type=exec` so boot doesn't wait for it):
  - multiport USB (a400000.usb) `power/wakeup` → disabled. A device on that port can no longer
    wake the laptop. The USB-C controllers keep wakeup.
  - forces `sync_state()` (`printf 1 > state_synced`) on every provider still waiting, **only if
    every consumer holding it is on the known never-binds list** (`1dfa000.crypto`,
    `3d6a000.gmu`). Anything else is logged and left alone, and the unit exits 1.
    Interconnects go right away. GCC / GPU CC go once the GMU has runtime PM (a6xx_gmu_init
    ran), or after 120 s regardless.
- `zenbook-a14-socsleep-sleep.service` (`Before=sleep.target`, like the EC unit): if the lid is
  open at suspend (EVIOCGSW on gpio-keys), gpio-keys wakeup (the lid only) is turned off for that
  suspend and back on after wake. Wake with a key or the power button. Opening a lid that was
  closed during that sleep won't wake it. Lid-close suspends keep lid wakeup.
- `zenbook-a14-socsleep status`: pending providers, wakeup settings, and as root aosd/cxsd/ddr
  counts. `zenbook-a14 status` shows it.
- Undo: `sudo zenbook-a14 disable socsleep` (wakeups back on now; the forced sync lasts until
  reboot).

Once a kernel binds those consumers itself (a GMU driver, or QCE built), nothing is pending
and `boot` has nothing to do. If a new kernel adds a different blocker, `boot` refuses it.

Not covered yet:
- USB-C ports with a device connected: dwc3 then arms DP *falling* edge. Not tested under aosd.
- Power button wake from aosd: not tested.
- The SoC enters/exits aosd ~11×/s while asleep (B: 811 entries in 74 s, 90 % residency), in
  step with ADSP wakeups (~22/s). Probably pmic_glink / battmgr or audio on the ADSP. Possible
  follow-up.
