# Zenbook A14 Fn keys (asus-fnkeys)

Fedora's aarch64 kernel has no `hid-asus`, so the Fn keys on the keyboard (HID 0B05:0220) send
ASUS vendor reports (id 0x5a) that nothing handles. `asus-fnkeys` reads them from hidraw:
- Fn+F5 / Fn+F6 → screen brightness down/up (uinput)
- Fn+F11 → touchpad toggle (F21)
- Fn+F4 → keyboard backlight 0→1→2→3, sent straight to the keyboard. The level is saved in
  `/var/lib/asus-fnkeys/kbd-level`, which the EC sleep hook also restores after wake.

This version ignores Fn+Esc. Fn lock is EC/ACPI-controlled and isn't reachable from the keyboard.

**2026-12-02: Fn+F4 did nothing after tonight's power cycles.** The daemon got the key (the saved
level went 0 → 1 → 3) and sent `5a "ASUS Tech.Inc."` + `5a ba c5 c4 <level>`, but the light didn't
change. The EC sleep hook's sequence, the one measured to work (`../ec`), is `5a d0 8f 01` +
`5a ba c5 c4 <level>`. This daemon never sent `5a d0 8f 01`; only the post-suspend hook did. So
after a full power-off the keyboard apparently ignored the level until the first suspend. The
daemon now sends `5a d0 8f 01` before every level. Not yet checked on the hardware: after
`sudo zenbook-a14 enable fnkeys` the light should come on at the saved level right away, and
Fn+F4 should cycle it, also after a cold boot. The keyboard is found by HID id, so its hidraw
number changing between boots (hidraw1/hidraw2) doesn't matter.

Install / remove: `sudo ../../zenbook-a14 enable fnkeys` / `disable fnkeys`.
Copied on 2026-11-19 from `~/.local/share/asus-fnkeys/`, which is now superseded. Its version
(20:18) is newer than the copy that was installed (20:14, still had the Fn-lock toggle).
