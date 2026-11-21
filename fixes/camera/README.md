# Zenbook A14 (UX3407QA, X1P42100 "Purwa") front camera on Fedora 7.2.15: work in progress

> Managed by `../../zenbook-a14` (enable / disable / rebuild for a new kernel); see `../../README.md`.

The RGB webcam is an **OmniVision OV02C10** (CCI1 bus 1 @0x36, CSIPHY4, 2 lanes @400 MHz, MCLK4
19.2 MHz). The IR camera (Himax HM1092 on CSIPHY0) is out of scope: it needs a new driver plus a
700 mA IR flash.

**Status (2026-11-10): WORKING at runtime.** The staged re-test passed all stages: sensor probe, media
graph ov02c10 -> msm_csiphy4 [ENABLED], and libcamera "Internal front camera" capturing at ~30 fps.
PipeWire offers it as "Built-in Front Camera" (the raw CAMSS V4L2 nodes are hidden by
~/.config/wireplumber/wireplumber.conf.d/62-zenbook-a14-camera.conf). Boot persistence + privacy
LED: `install/camera-enable.sh`, then reboot. Undo: `install/camera-disable.sh`.

### Privacy LED
The patched ov02c10 registers an LED trigger, "ov02c10-camera", that is on while the sensor is
powered (kernel-driven). The udev rule 90-zenbook-a14-camera-led.rules attaches
white:camera-indicator to it when the driver binds.

### Known limitations
- libcamera: no ov02c10 sensor helper / tuning file (uncalibrated softISP), and the 7.2 driver lacks
  crop selection. Auto-exposure and colour are basic.
- Firefox needs about:config `media.webrtc.camera.allow-pipewire=true`; Chrome needs
  chrome://flags/#enable-webrtc-pipewire-camera.
- The IR camera (HM1092) is not supported.

### First test: the freeze (root cause)
`cci_probe()` -> `cci_reset()` always waits on **master[0]**'s completion, but the driver only calls
`init_completion()` for buses with a DT child. The overlay described only `i2c-bus@1` (so as not to
claim gpio105/106), which left master[0] with an uninitialised wait queue. The result was a
`list_add corruption. prev is NULL` BUG inside `wait_for_completion_timeout()` with the completion
spinlock held and IRQs off: that CPU died, and every other CPU soft-locked in IPIs. camcc had
probed fine; CAMSS and the sensor had not loaded yet.
Fix: the patched `i2c-qcom-cci.ko` initialises all masters' completions up front (a latent upstream
bug; upstream DTs always describe both buses). The re-test is staged (A camcc/regulators/CCI ->
B sensor -> C CAMSS -> D libcamera), holds the sensor and CAMSS drivers back via /run/modprobe.d,
and syncs the log after each stage.

## What 7.2.15 lacks, and what this provides
| Piece | 7.2.15 | Here |
|---|---|---|
| camcc driver for X1P42100 | yes (`camcc-x1p42100`, no PLL8, so the A14 series' PLL8 workaround isn't needed) | DT node only |
| CAMSS X1P42100 | no (X1E only) | `qcom-camss.ko`: backport of "media: camss: add support for purwa platform" v5, with **legacy CSIPHY0/4** (7.2 drives CSIPHYs itself; v5 needs the unmerged PHY API) |
| CCI | yes | `i2c-qcom-cci.ko` + "Select pinctrl states during runtime PM" (no SDA/SCL back-powering) |
| OV02C10 | yes | `ov02c10.ko` + power sequencing fix (supplies before MCLK), hand-applied to 7.2 |
| Device tree | no camcc/cci/camss/sensor/rails | `zenbook_cam_overlay.ko` (runtime overlay, removable) |
| libcamera / PipeWire | 0.7.2 with qcom-camss + simple + softISP; pipewire-plugin-libcamera | – |

Verification: vanilla builds of camss, cci and ov02c10 from kernel.org v7.2.15 are code-identical to
Fedora's stock modules. The patched builds have zero warnings at W=1. The overlay merges cleanly with
the boot DTB, all 16 `__fixups__` labels exist in the live tree, and register ranges decode with
soc@0's 2/2 cells. The pin functions (`aon_cci` gpio235/236, `cam_aon` gpio100, gpio237 reset) were
checked against 7.2's pinctrl-x1e80100.c.

## Overlay content (dt/x1p42100-asus-zenbook-a14-camera.dtso)
- camcc `qcom,x1p42100-camcc` @ade0000 (from the Purwa videocc/camcc v5 6/6 patch)
- cci1 @ac16000, **only i2c-bus@1** and its pins (gpio105/106 of bus 0 are not claimed)
- camss `qcom,x1p42100-camss` @acb7000: the Purwa v5 layout + csiphy0 (0xace4000) / csiphy4 (0xacec000);
  port@1 = CSIPHY4 (clock-lanes 7, data-lanes 0 1, as the legacy X13s binding)
- rails: new `regulators-8` PM8010 'm' ldo3 1.8 V (dovdd); new `regulators-9` PM8550 'b' **ldo7
  only** 2.8 V (avdd/dvdd), because the existing regulators-0 has already probed and lacks ldo7
- sensor: reset gpio237, MCLK4 19.2 MHz, `orientation = <0>` (front)
- **No privacy LED link**: led-camera-indicator has no label for an overlay to reference. The
  LED will NOT light while the camera is on.

## Test / undo
- `sudo install/camera-test.sh`: installs `kernels/<running kernel>/modules/` into `updates/zenbook-cam/`, checks that the camera
  pins are unclaimed, runs `sync`, loads the overlay, and logs to `install/camera-test-*.log`.
- `sudo install/camera-test.sh unload` removes the overlay. A reboot also clears everything (no autoload).
- Full removal: `sudo ../../zenbook-a14 disable camera` (every kernel).

## Per-kernel bundles
`kernels/<kernel>/`: `patches/` (the series), `BASE` (the upstream tag it applies to), `modules/`
(qcom-camss, i2c-qcom-cci, ov02c10, zenbook_cam_overlay), `SHA256SUMS`, `vanilla/` (unpatched BASE
sources, plus `objs.txt`). Only 7.2.15-200.fc44 exists. camss.c and camss-vfe.c changed by v7.3.4,
so `zenbook-a14 rebuild 7.3.4-300.fc45.aarch64 camera` stops at the patch gate: port the series into
`kernels/7.3.4-300.fc45.aarch64/patches/` with `BASE` = v7.3.4, then rebuild.

## Sources (patchwork.kernel.org series ids)
Purwa CAMSS v5 1182190 · Hamoa camera DTSI v7 1167605 / v3 1072868 · Purwa videocc/camcc v5 1090801
· A14 HM1092 + camera v1 1109207 · CCI/OV02C10 power cycling v1 1191071 · XPS13 front camera v4 1183470
