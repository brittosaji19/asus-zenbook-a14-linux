# Zenbook A14 Fn keys (asus-fnkeys)

Fedora's aarch64 kernel has no `hid-asus`, so the Fn keys on the keyboard (HID 0B05:0220) send
ASUS vendor reports (id 0x5a) that nothing handles. `asus-fnkeys` reads them from hidraw:
- Fn+F5 / Fn+F6 → screen brightness down/up (uinput)
- Fn+F11 → touchpad toggle (F21)
- Fn+F4 → keyboard backlight 0→1→2→3, sent straight to the keyboard. The level is saved in
  `/var/lib/asus-fnkeys/kbd-level`, which the EC sleep hook also restores after wake.

This version ignores Fn+Esc. Fn lock is EC/ACPI-controlled and isn't reachable from the keyboard.

Install / remove: `sudo ../../zenbook-a14 enable fnkeys` / `disable fnkeys`.
Copied on 2026-11-19 from `~/.local/share/asus-fnkeys/`, which is now superseded. Its version
(20:18) is newer than the copy that was installed (20:14, still had the Fn-lock toggle).
