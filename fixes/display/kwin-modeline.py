#!/usr/bin/python3 -I
"""kwin-modeline: list KWin's output modes and add exact custom modelines.

KWin (6.8+) keeps per-output custom modes, but kscreen-doctor can only add
modes that libxcvt generates from width/height/refresh. This talks the
kde_output_management_v2 protocol directly (stdlib only, no Wayland bindings)
so that a custom mode can carry exact timings (kde_mode_list_v2.add_cvt).

  kwin-modeline.py list [OUTPUT]
  kwin-modeline.py add OUTPUT CLOCK_KHZ HDISP HSS HSE HTOT VDISP VSS VSE VTOT [+hsync|-hsync] [+vsync|-vsync]
  kwin-modeline.py remove OUTPUT INDEX          (remove custom mode INDEX from list)
  kwin-modeline.py set OUTPUT INDEX             (switch to mode INDEX from list; KWin keeps it)
  kwin-modeline.py try OUTPUT INDEX [SECONDS]   (switch to mode INDEX from list, switch back after SECONDS, default 20)

Custom modes are kept by KWin itself (~/.config/kwinoutputconfig.json,
"customModes"), and show up in System Settings > Display like any other mode.
"""
import os
import socket
import struct
import sys
import time

# opcodes (from plasma-wayland-protocols kde-output-{device,management}-v2.xml)
WL_DISPLAY_SYNC, WL_DISPLAY_GET_REGISTRY = 0, 1
WL_REGISTRY_BIND = 0
MGMT_CREATE_CONFIGURATION, MGMT_CREATE_MODE_LIST = 0, 1
CFG_MODE, CFG_APPLY, CFG_DESTROY, CFG_SET_CUSTOM_MODES = 1, 5, 6, 28
MODELIST_DESTROY, MODELIST_ADD_CVT = 0, 5
DEV_CURRENT_MODE, DEV_MODE, DEV_DONE, DEV_ENABLED, DEV_NAME = 1, 2, 3, 6, 14
MODE_SIZE, MODE_REFRESH, MODE_PREFERRED, MODE_REMOVED, MODE_FLAGS, MODE_CVT = range(6)
REG_OUTPUT = 1

MODE_FLAG_CUSTOM = 0x1
DRM_MODE_FLAG_PHSYNC, DRM_MODE_FLAG_NHSYNC = 0x1, 0x2
DRM_MODE_FLAG_PVSYNC, DRM_MODE_FLAG_NVSYNC = 0x4, 0x8

MGMT_VERSION = 22    # add_cvt
DEVICE_VERSION = 24  # mode.cvt


def u32(*v):
    return struct.pack("<%dI" % len(v), *v)


def wl_string(s):
    b = s.encode() + b"\0"
    return u32(len(b)) + b + b"\0" * (-len(b) % 4)


def read_string(p, off):
    n = struct.unpack_from("<I", p, off)[0]
    s = p[off + 4:off + 4 + n - 1].decode(errors="replace")
    return s, off + 4 + n + (-n % 4)


class Mode:
    def __init__(self, oid):
        self.id = oid
        self.size = (0, 0)
        self.refresh = 0
        self.preferred = False
        self.flags = 0
        self.cvt = None
        self.removed = False

    def describe(self):
        w, h = self.size
        s = "%dx%d@%.3f" % (w, h, self.refresh / 1000)
        tags = []
        if self.preferred:
            tags.append("preferred")
        if self.flags & MODE_FLAG_CUSTOM:
            tags.append("custom")
        if self.cvt:
            c = self.cvt
            s += "  %.2f MHz  %d %d %d %d / %d %d %d %d" % (
                c[0] / 1000, c[1], c[2], c[3], c[4], c[6], c[7], c[8], c[9])
        return s + ("  [" + ", ".join(tags) + "]" if tags else "")


class Device:
    def __init__(self, oid):
        self.id = oid
        self.name = "?"
        self.enabled = False
        self.current = None
        self.modes = []


class Client:
    def __init__(self):
        path = os.path.join(os.environ["XDG_RUNTIME_DIR"], os.environ.get("WAYLAND_DISPLAY", "wayland-0"))
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.connect(path)
        self.next_id = 2
        self.handlers = {1: self._on_display}
        self.buf = b""
        self.globals = {}
        self.devices = {}
        self.modes = {}
        self.sync_done = set()
        self.cfg_result = {}
        self.registry = self.new_id(self._on_registry)
        self.send(1, WL_DISPLAY_GET_REGISTRY, u32(self.registry))
        self.roundtrip()

    def new_id(self, handler):
        oid = self.next_id
        self.next_id += 1
        self.handlers[oid] = handler
        return oid

    def send(self, oid, opcode, payload=b""):
        self.sock.sendall(u32(oid, ((8 + len(payload)) << 16) | opcode) + payload)

    def dispatch_one(self):
        while len(self.buf) < 8:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise SystemExit("kwin-modeline: compositor closed the connection")
            self.buf += chunk
        oid, word = struct.unpack_from("<II", self.buf)
        size, opcode = word >> 16, word & 0xFFFF
        while len(self.buf) < size:
            self.buf += self.sock.recv(65536)
        payload, self.buf = self.buf[8:size], self.buf[size:]
        handler = self.handlers.get(oid)
        if handler:
            handler(oid, opcode, payload)

    def roundtrip(self):
        cb = self.new_id(self._on_callback)
        self.send(1, WL_DISPLAY_SYNC, u32(cb))
        while cb not in self.sync_done:
            self.dispatch_one()

    # --- event handlers -------------------------------------------------
    def _on_display(self, oid, op, p):
        if op == 0:  # error(object, uint, string)
            obj, code = struct.unpack_from("<II", p)
            msg, _ = read_string(p, 8)
            raise SystemExit("kwin-modeline: protocol error on object %d (code %d): %s" % (obj, code, msg))
        if op == 1:  # delete_id
            self.handlers.pop(struct.unpack_from("<I", p)[0], None)

    def _on_callback(self, oid, op, p):
        self.sync_done.add(oid)

    def _on_registry(self, oid, op, p):
        if op == 0:
            name = struct.unpack_from("<I", p)[0]
            iface, off = read_string(p, 4)
            version = struct.unpack_from("<I", p, off)[0]
            self.globals.setdefault(iface, []).append((name, version))

    def bind(self, iface, want, handler):
        name, version = self.globals[iface][0]
        return self._bind(name, iface, min(version, want), handler)

    def _bind(self, name, iface, version, handler):
        oid = self.new_id(handler)
        self.send(self.registry, WL_REGISTRY_BIND, u32(name) + wl_string(iface) + u32(version, oid))
        return oid

    def _on_device_registry(self, oid, op, p):
        if op == REG_OUTPUT:
            dev = struct.unpack_from("<I", p)[0]
            self.devices[dev] = Device(dev)
            self.handlers[dev] = self._on_device

    def _on_device(self, oid, op, p):
        d = self.devices[oid]
        if op == DEV_NAME:
            d.name, _ = read_string(p, 0)
        elif op == DEV_ENABLED:
            d.enabled = struct.unpack_from("<i", p)[0] != 0
        elif op == DEV_MODE:
            mid = struct.unpack_from("<I", p)[0]
            m = Mode(mid)
            self.modes[mid] = m
            d.modes.append(m)
            self.handlers[mid] = self._on_mode
        elif op == DEV_CURRENT_MODE:
            d.current = struct.unpack_from("<I", p)[0]

    def _on_mode(self, oid, op, p):
        m = self.modes[oid]
        if op == MODE_SIZE:
            m.size = struct.unpack_from("<ii", p)
        elif op == MODE_REFRESH:
            m.refresh = struct.unpack_from("<i", p)[0]
        elif op == MODE_PREFERRED:
            m.preferred = True
        elif op == MODE_FLAGS:
            m.flags = struct.unpack_from("<I", p)[0]
        elif op == MODE_CVT:
            m.cvt = struct.unpack_from("<12I", p)
        elif op == MODE_REMOVED:
            m.removed = True

    def _on_config(self, oid, op, p):
        if op == 0:
            self.cfg_result[oid] = ("applied", "")
        elif op == 1:
            prev = self.cfg_result.get(oid, (None, ""))[1]
            self.cfg_result[oid] = ("failed", prev)
        elif op == 2:
            reason, _ = read_string(p, 0)
            self.cfg_result[oid] = ("reason", reason)

    # --- high level -----------------------------------------------------
    def load_devices(self):
        if "kde_output_management_v2" not in self.globals:
            raise SystemExit("kwin-modeline: compositor has no kde_output_management_v2 (not KWin?)")
        if self.globals["kde_output_management_v2"][0][1] < MGMT_VERSION:
            raise SystemExit("kwin-modeline: KWin is too old for exact custom modes (needs kde_output_management_v2 v22)")
        self.mgmt = self.bind("kde_output_management_v2", MGMT_VERSION, lambda *a: None)
        if "kde_output_device_v2" in self.globals:
            for g in self.globals["kde_output_device_v2"]:
                oid = self._bind(g[0], "kde_output_device_v2", min(g[1], DEVICE_VERSION), self._on_device)
                self.devices[oid] = Device(oid)
        elif "kde_output_device_registry_v2" in self.globals:
            self.bind("kde_output_device_registry_v2", DEVICE_VERSION, self._on_device_registry)
        self.roundtrip()
        self.roundtrip()

    def device(self, name):
        for d in self.devices.values():
            if d.name == name:
                return d
        raise SystemExit("kwin-modeline: no output named %s (have: %s)" % (
            name, ", ".join(d.name for d in self.devices.values())))

    def apply(self, build):
        cfg = self.new_id(self._on_config)
        self.send(self.mgmt, MGMT_CREATE_CONFIGURATION, u32(cfg))
        build(cfg)
        self.send(cfg, CFG_APPLY)
        while self.cfg_result.get(cfg, ("", ""))[0] not in ("applied", "failed"):
            self.dispatch_one()
        result = self.cfg_result[cfg]
        self.send(cfg, CFG_DESTROY)
        self.roundtrip()
        return result

    def set_custom_modes(self, dev, cvts):
        def build(cfg):
            lst = self.new_id(lambda *a: None)
            self.send(self.mgmt, MGMT_CREATE_MODE_LIST, u32(lst))
            for c in cvts:
                self.send(lst, MODELIST_ADD_CVT, u32(*c))
            self.send(cfg, CFG_SET_CUSTOM_MODES, u32(dev.id, lst))
            self.send(lst, MODELIST_DESTROY)
            # Keep the current mode unless it is a custom mode being removed.
            cur = self.modes.get(dev.current)
            if cur and (not cur.flags & MODE_FLAG_CUSTOM or cur.cvt in cvts):
                self.send(cfg, CFG_MODE, u32(dev.id, cur.id))
        return self.apply(build)

    def set_mode(self, dev, mode_id):
        return self.apply(lambda cfg: self.send(cfg, CFG_MODE, u32(dev.id, mode_id)))


def print_device(d):
    print("%s (%s)" % (d.name, "enabled" if d.enabled else "disabled"))
    for i, m in enumerate(live_modes(d)):
        cur = "*" if m.id == d.current else " "
        print("  %s %3d  %s" % (cur, i, m.describe()))


def live_modes(d):
    return [m for m in d.modes if not m.removed]


def custom_cvts(d):
    return [m.cvt for m in d.modes if not m.removed and m.flags & MODE_FLAG_CUSTOM and m.cvt]


def parse_modeline(args):
    nums = [int(a) for a in args[:9]]
    clock, hd, hss, hse, ht, vd, vss, vse, vt = nums
    if not (hd < hss < hse <= ht and vd < vss < vse <= vt):
        raise SystemExit("kwin-modeline: timings must satisfy display < sync start < sync end <= total")
    flags = 0
    for a in args[9:]:
        flags |= {"+hsync": DRM_MODE_FLAG_PHSYNC, "-hsync": DRM_MODE_FLAG_NHSYNC,
                  "+vsync": DRM_MODE_FLAG_PVSYNC, "-vsync": DRM_MODE_FLAG_NVSYNC}[a.lower()]
    return (clock, hd, hss, hse, ht, 0, vd, vss, vse, vt, 0, flags)


def main(argv):
    if len(argv) < 2 or argv[1] in ("-h", "--help"):
        print(__doc__.strip())
        return 0
    cmd = argv[1]
    c = Client()
    c.load_devices()
    if cmd == "list":
        for d in c.devices.values():
            if len(argv) < 3 or d.name == argv[2]:
                print_device(d)
        return 0
    dev = c.device(argv[2])
    if cmd == "add":
        new = parse_modeline(argv[3:])
        cvts = custom_cvts(dev)
        if new in cvts:
            print("already there")
            return 0
        status, reason = c.set_custom_modes(dev, cvts + [new])
        print("set_custom_modes:", status, reason)
        c.roundtrip()
        print_device(dev)
        return 0 if status == "applied" else 1
    if cmd == "remove":
        modes = live_modes(dev)
        index = int(argv[3])
        if not 0 <= index < len(modes) or not modes[index].flags & MODE_FLAG_CUSTOM:
            raise SystemExit("kwin-modeline: mode %d of %s is not a custom mode (see list)" % (index, dev.name))
        cvts = [c for c in custom_cvts(dev) if c != modes[index].cvt]
        status, reason = c.set_custom_modes(dev, cvts)
        print("set_custom_modes:", status, reason)
        c.roundtrip()
        print_device(dev)
        return 0 if status == "applied" else 1
    if cmd == "set":
        modes = live_modes(dev)
        index = int(argv[3])
        if not 0 <= index < len(modes):
            raise SystemExit("kwin-modeline: %s has no mode %d (see list)" % (dev.name, index))
        status, reason = c.set_mode(dev, modes[index].id)
        print("set %s to %s: %s %s" % (dev.name, modes[index].describe(), status, reason))
        return 0 if status == "applied" else 1
    if cmd == "try":
        modes = live_modes(dev)
        index = int(argv[3])
        if not 0 <= index < len(modes):
            raise SystemExit("kwin-modeline: %s has no mode %d (see list)" % (dev.name, index))
        target = modes[index].id
        seconds = float(argv[4]) if len(argv) > 4 else 20
        old = dev.current
        print("switching %s to %s" % (dev.name, c.modes[target].describe()))
        status, reason = c.set_mode(dev, target)
        print("apply:", status, reason)
        if status != "applied":
            return 1
        sys.stdout.flush()
        time.sleep(seconds)
        status, reason = c.set_mode(dev, old)
        print("reverted to %s: %s %s" % (c.modes[old].describe(), status, reason))
        return 0
    raise SystemExit("kwin-modeline: unknown command %s" % cmd)


if __name__ == "__main__":
    sys.exit(main(sys.argv))
