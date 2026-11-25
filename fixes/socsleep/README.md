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
- `zenbook-a14-socsleep-sleep.service` (`Before=sleep.target`, `WantedBy=sleep.target`, like the
  EC unit):
  - if the lid is open at suspend (EVIOCGSW on gpio-keys), gpio-keys wakeup (the lid only) is
    turned off for that suspend and back on after wake. Wake with a key or the power button.
    Opening a lid that was closed during that sleep won't wake it. Lid-close suspends keep lid
    wakeup.
  - re-binds any USB xHCI that died this boot (see "Dead USB-C xHCI" below), so the suspend can
    work.
- `zenbook-a14-socsleep usb-recover [NAME]`: the same by hand; NAME re-binds a healthy one too.
- `zenbook-a14-socsleep status`: pending providers, wakeup settings, xHCI state, and as root
  aosd/cxsd/ddr counts. `zenbook-a14 status` shows it.
- Undo: `sudo zenbook-a14 disable socsleep` (wakeups back on now; the forced sync lasts until
  reboot).

Once a kernel binds those consumers itself (a GMU driver, or QCE built), nothing is pending
and `boot` has nothing to do. If a new kernel adds a different blocker, `boot` refuses it.

## Dead USB-C xHCI: every suspend fails (2026-11-24/25)
The laptop stayed awake for hours with the lid closed (warm, fan on). Every suspend failed:
`xhci-hcd xhci-hcd.3.auto: PM: failed to suspend async: error -22`, then the s2idle fallback
the same, then PowerDevil again ~11 s later (2277 tries on 11-24, ~6 h on 11-25).
- Earlier the same boot that xHCI had died: `xHCI host not responding to stop endpoint command`
  / `assume dead` / `HC died; cleaning up`. All 4 deaths (11-24 12:42 a800000 and 12:43 a600000,
  12:44 a800000, 11-25 14:39 a600000) came 2-6 s (+ the 5 s command timeout) after the external
  monitor's built-in USB hub (USB-C with USB passthrough: GenesysLogic 05e3:0625 SuperSpeed +
  05e3:0610, carrying a 2.4G keyboard, a Logitech receiver and the monitor's USB-I2C) came up at
  **SuperSpeed**. When it came up USB2 only (4-lane DP), nothing died. Display keeps working
  either way (DP doesn't go through the xHCI), so it looks like "USB only works on one port":

  | when | port (con / controller) | hub came up as | result |
  |---|---|---|---|
  | 11-23 16:44 | con1 / a600000 | USB2 only | fine for 45 min |
  | 11-24 00:53 | con2 / a800000 | USB2 only | fine for 46 min |
  | 11-24 12:42:21 (replug of a working USB2 session) | con2 / a800000 | USB2 + SuperSpeed | died after 11 s |
  | 11-24 12:42:54 | con1 / a600000 | SuperSpeed only | died after 7 s, no device ever showed up |
  | 11-24 12:44:38 (after reboot) | con2 / a800000 | USB2 + SuperSpeed | died after 9 s |
  | 11-25 14:39:35 | con1 / a600000 | USB2 + SuperSpeed | died after 13 s |

- Likely cause (v7.3.4; the PHY switch is confirmed, the xHC dying on it not yet): the monitor was set to USB 2.0
  all along, i.e. 4-lane DP (pin assignment C). A USB-C plug-in starts in USB mode, so the hub's
  SuperSpeed half can link up first; when DP alt mode is configured ~1 s later (2509.6 s SS up,
  ~2510.9 s the xHC stopped answering), `qmp_combo_typec_mux_set()` switches the combo PHY to
  `QMPPHY_MODE_DP_ONLY`: `qmp_combo_usb_power_off()` + PHY re-init, with nothing telling the
  dwc3 / xHCI. The live SuperSpeed port loses its PIPE clock and the xHC hangs on the next
  command. Upstream knows the gap: the 4-lane DP series notes the USB controller then loses its
  PIPE clock and would have to be put in USB2 mode, and "4-lane DP + USB2" is left unhandled.
  A plug-in where DP was configured before SuperSpeed trained is the "USB2 only, fine" case,
  hence the randomness (same port, replugged 3 s later: USB2 only → SuperSpeed → dead).
  PHY debug (stage 5, 11-25 23:05, `file phy-qcom-qmp-combo.c +p`), per plug-in:

  | monitor USB-C setting | at plug-in | 0.48 s later |
  |---|---|---|
  | USB 3 | USB3-only (2) | USB3+DP (0): USB3 powered again right after the re-init |
  | USB 2.0 | USB3-only (2) | **DP-only (1)**: USB3 PHY off for good |
- Workarounds: the monitor in its USB 3 / "high data speed" mode (2-lane DP + USB3, PHY stays
  USB3+DP; costs display bandwidth) should avoid the switch: stage 5 tests it. Making a USB-C
  controller USB2-only (`maximum-speed = "high-speed"` + `qcom,select-utmi-as-pipe-clk`, which
  dwc3-qcom supports) would need a DT change before dwc3 probes. Disabling the SuperSpeed root
  port from Linux (`usbN-port1/disable`) doesn't work: the xHC has no port power control
  (HCCPARAMS1 PPC=0).
- Why suspend fails (v7.3.4): `usb_hc_died()` marks both root hubs NOTATTACHED, so their suspend
  is skipped and `hcd->state` never becomes HC_STATE_SUSPENDED. `xhci_suspend()` then returns
  -EINVAL, every time, until the controller is re-probed. The USB-C port is dead too.
- The dead controller is wedged: re-binding the xHCI right away fails every time
  (`Host halt failed, -110` / `probe with driver xhci-hcd failed with error -110`, 11-25 22:31).
  Only a dwc3 core reset brings it back, and a system suspend with the controller's wakeup off
  does one (v7.3.4 `dwc3_suspend_common()` → `dwc3_core_exit()`, resume →
  `dwc3_core_init_for_resume()`).
- Fix, in `zenbook-a14-socsleep-sleep.service`:
  - before suspend: scan this boot's kernel log. An xHCI whose last word is `HC died`, a -22
    suspend failure or a failed probe (not `new USB bus registered`), or that has no driver, is
    unbound and bound once (only the xHCI: dwc3 core, PHYs and Type-C side stay). When that fails
    it is left unbound with the controller's wakeup off, so the suspend works and resets the core.
  - after wake: bind it again (3 tries), wakeup back on.
  - Catch: dwc3-qcom's suspend reads the xHCI's drvdata (`dwc3_qcom_read_usb2_speed()`): runtime
    suspend always, system suspend with wakeup on. With no driver bound that is a NULL
    dereference. So runtime PM is pinned `on` while it is unbound, and wakeup is off (`disable
    socsleep` restores it).
  - By hand: `sudo zenbook-a14-socsleep usb-recover`; for a wedged one, suspend once first.
- Test: `sudo install/failed-suspend-test.sh` (log: `install/failed-suspend-test.log`).

| check | result |
|---|---|
| detection on past boots (journal) | -3: .2 + .3, -2: .3, -1: .2, current: none (matches every incident) |
| forced failed suspend: both hook units stop, post hooks run (stage 1, 11-25 22:30) | **yes** |
| re-bind a healthy USB-C xHCI (stage 2: a800000) | **yes**: bound again at once, root hubs back, control/wakeup unchanged; port not exercised |
| reproduced: monitor on a600000, USB2 + SuperSpeed (2509 s) | died 6.6 s after enumerating (`Timeout waiting for reset device command` too) |
| re-bind the dead one before suspend | **no**: `Host halt failed, -110` (wedged); left unbound, wakeup off |
| suspend with it unbound + wakeup off (stages 3, 4) | **yes**, twice (10 s, 9 s; aosd 77 % / 90 %), no crash |
| bind after that suspend (core reset): port works again | ? (post hook added after this run) |
| PHY with the monitor in USB 2.0 mode: USB3-only, then DP-only 0.48 s later (stage 5b) | **yes** (that port had no xHCI, so no death data) |
| xHCI dies when SuperSpeed linked inside that window, monitor in USB 2.0 mode | ? |
| monitor in USB 3 mode: xHCI survives (stage 5a) | ? (11-25 23:05 run: plugged into the port with no xHCI; earlier autosuspend / LPM run invalid: plugged into the port with no xHCI, and `--since` counted the old death; test now uses cursors) |

Not covered yet:
- USB-C ports with a device connected: dwc3 then arms DP *falling* edge. Not tested under aosd.
- Power button wake from aosd: not tested.
- The SoC enters/exits aosd ~11×/s while asleep (B: 811 entries in 74 s, 90 % residency), in
  step with ADSP wakeups (~22/s). Probably pmic_glink / battmgr or audio on the ADSP. Possible
  follow-up.
