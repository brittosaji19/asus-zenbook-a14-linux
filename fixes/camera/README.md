# Zenbook A14 (UX3407QA, X1P42100 "Purwa") front camera on Fedora (7.2.15, 7.3.6): work in progress

> Managed by `../../zenbook-a14` (enable / disable / rebuild for a new kernel); see `../../README.md`.

The RGB webcam is an **OmniVision OV02C10** (CCI1 bus 1 @0x36, CSIPHY4, 2 lanes @400 MHz, MCLK4
19.2 MHz). The IR camera (Himax HM1092 on CSIPHY0) is out of scope: it needs a new driver plus a
700 mA IR flash.

**Status (2026-11-10): WORKING at runtime.** The staged re-test passed all stages: sensor probe, media
graph ov02c10 -> msm_csiphy4 [ENABLED], and libcamera "Internal front camera" capturing at ~30 fps.
PipeWire offers it as "Built-in Front Camera" (the raw CAMSS V4L2 nodes are hidden by
~/.config/wireplumber/wireplumber.conf.d/62-zenbook-a14-camera.conf). Boot persistence + privacy
LED: `install/camera-enable.sh`, then reboot. Undo: `install/camera-disable.sh`.

**2026-12-01: ported to 7.3.6-300.fc45, not tested on the hardware yet.** All 5 patches rebase
from v7.2.15 onto v7.3.6 with unchanged diffs. **The overlay changed:** since 7.3 the base DT has
its own camcc node (`&camcc`, clock-controller@ade0000), and the old overlay module refused to
load when that node existed (-EEXIST, "camera nodes already present"). So it never worked on
any 7.3 kernel. The overlay now uses the base tree's camcc instead of adding one, and the module
requires it. Before `camera-enable.sh`, run the staged `sudo install/camera-test.sh` on 7.3.6
(stage A now only adds regulators and CCI: camcc is already bound at boot).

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

Verification (7.3.6-300.fc45, kernel.org `v7.3.6` 1a0388846): upstream changed `camss-vfe.c` (VFE
reset only when the last stream stops) and `camss.c` (X1E VFE-lite clocks gain `gcc_axi_hf`; our
Purwa tables are separate and unchanged, and their CSIDs already hold `gcc_axi_hf`), plus
`camss-ispif.c` and `camss-vfe-17x.c`, which the series doesn't touch. Purwa CAMSS is still not
upstream. Applied to v7.2.15 and rebased: `git range-diff` shows all 5 patches identical. Vanilla
v7.3.6 builds of camss, cci and ov02c10 are code-identical to Fedora's 7.3.6 modules. The patched
and overlay builds have no W=1 warnings. `camcc-x1p42100.c` only gained `const` since 7.2.15. In
the live 7.3.6 tree (running, read-only checks), the stock camcc node matches the old overlay's
property for property (same reg, the same 4 clocks, MXC/MMCX, low_svs, cells). No other node,
pin state or label the overlay adds exists yet, and all 17 external labels (`&camcc` included)
resolve. The pin functions are unchanged in v7.3.6's pinctrl-x1e80100.c. The new .dtbo is built
as before (cpp + kernel-devel's `scripts/dtc/dtc -@`). That pipeline reproduces the old
`camera_dtbo.h` byte for byte from the old .dtso.

Verification (7.3.8-300.fc45, kernel.org `v7.3.8` 5c9866169944, 2026-12-15): every camera source
(the 45 `vanilla/` files) is byte-identical in v7.3.6 and v7.3.8, so the 7.3.6 series passes the
gate unchanged (`BASE` stays v7.3.6). Vanilla v7.3.8 builds of camss, cci and ov02c10 are
code-identical to Fedora's 7.3.8 modules. The patched and overlay builds have no W=1 warnings. In
the live 7.3.8 tree (read-only checks), all 12 external labels in the overlay's `__fixups__` resolve (`&camcc`
is still `qcom,x1p42100-camcc` @ade0000), and none of the 10 labels or the nodes it adds (cci1,
camss, regulators-8/9) exist yet.

## Overlay content (dt/x1p42100-asus-zenbook-a14-camera.dtso)
- camcc: none. It references the base tree's `&camcc` (7.3 and later). Up to 2026-11-30 it added
  `qcom,x1p42100-camcc` @ade0000 itself (from the Purwa videocc/camcc v5 6/6 patch), which 7.2
  lacked. The 7.2.15 bundle's overlay module is that version.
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
sources, plus `objs.txt`).

| kernel | BASE | notes |
|---|---|---|
| 7.3.8-300.fc45 | v7.3.6 | the 7.3.6 bundle's patches and overlay (no camera source changed in v7.3.8). Not tested on the hardware yet |
| 7.3.6-300.fc45 | v7.3.6 | same 5 patches; overlay uses the base tree's camcc. Not tested on the hardware yet |
| 7.2.15-200.fc44 | v7.2.15 | tested (2026-11-10); overlay adds its own camcc. No longer installed |

7.3.4 has no camera bundle. The 6 patched files are identical in v7.3.4 and v7.3.6, so
`zenbook-a14 rebuild 7.3.4-300.fc45.aarch64 camera` would take the 7.3.6 series and pass the gate.

To regenerate `overlay-module/camera_dtbo.h` after editing the .dtso: `cpp -nostdinc -undef -D__DTS__
-x assembler-with-cpp -P -I $K/include -I $K/scripts/dtc/include-prefixes <dtso>`, then
`$K/scripts/dtc/dtc -@ -I dts -O dtb`, with `K=/usr/src/kernels/<kver>`. Write the bytes as
the existing header does (12 per line, no comma after the last).

## Sources (patchwork.kernel.org series ids)
Purwa CAMSS v5 1182190 · Hamoa camera DTSI v7 1167605 / v3 1072868 · Purwa videocc/camcc v5 1090801
· A14 HM1092 + camera v1 1109207 · CCI/OV02C10 power cycling v1 1191071 · XPS13 front camera v4 1183470
