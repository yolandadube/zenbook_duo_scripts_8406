#!/usr/bin/python3
"""Special keys for the ASUS Zenbook Duo UX8406MA keyboard.

Stand-in until the kernel's hid-asus driver supports this keyboard. It wakes up
the keyboard's hotkeys, then passes them on as normal keys (brightness and so
on) through a virtual input device. If hid-asus already drives the keyboard,
this program leaves it alone.

Only hotkey reports (ID 0x5a) are looked at. Normal typing is never logged.
"""
import fcntl
import glob
import os
import select
import signal
import socket
import struct
import time

REPORT = 0x5A
HELLO = bytes([REPORT]) + b"ASUS Tech.Inc.\0"          # 16 bytes
HIDIOCSFEATURE_16 = 0xC0004806 | (16 << 16)
KEYBOARDS = {("0003", "00000B05", "00001B2C"),         # docked / USB cable
             ("0005", "00000B05", "00001B2D")}         # Bluetooth

# Codes from the mainline hid-asus driver -> Linux input key codes
KEYS = {
    0x10: 224,   # brightness down
    0x20: 225,   # brightness up
    0x35: 431,   # display off
    0x6C: 142,   # sleep
    0x7C: 248,   # microphone mute
    0x85: 212,   # camera
    0x7E: 149,   # emoji key: opens Characters (Launch2)
    0x86: 171,   # MyASUS key: opens Settings
    0x9C: 202,   # swap screens (Launch3)
    0x9D: 203,   # Fn+F, next power mode (Launch4)
    0x88: 247,   # airplane mode
}
BACKLIGHT = 0xC7                                       # keyboard light: 0-3
IGNORED = {0x00, 0x3D, 0xFF}                           # 0x3d: sent by itself, not a key


class VirtualKeys:
    def __init__(self):
        self.fd = os.open("/dev/uinput", os.O_WRONLY | os.O_NONBLOCK)
        fcntl.ioctl(self.fd, 0x40045564, 1)            # UI_SET_EVBIT EV_KEY
        for code in KEYS.values():
            fcntl.ioctl(self.fd, 0x40045565, code)     # UI_SET_KEYBIT
        setup = struct.pack("HHHH80sI", 0x06, 0x0B05, 0x1B2C, 1,
                            b"ASUS Zenbook Duo Hotkeys", 0)
        fcntl.ioctl(self.fd, 0x405C5503, setup)        # UI_DEV_SETUP
        fcntl.ioctl(self.fd, 0x5501)                   # UI_DEV_CREATE

    def emit(self, code, value):
        event = "llHHi"
        os.write(self.fd, struct.pack(event, 0, 0, 1, code, value)
                 + struct.pack(event, 0, 0, 0, 0, 0))


class Keyboard:
    def __init__(self, fd, name):
        self.fd, self.name = fd, name
        self.held = None
        self.hello_at = [0.0, time.monotonic() + 2.5]  # it can reset once


class Service:
    def __init__(self, keys):
        self.keys = keys
        self.keyboards = {}
        self.light = None                              # unknown until used

    def feature(self, kb, data):
        fcntl.ioctl(kb.fd, HIDIOCSFEATURE_16, bytearray(data.ljust(16, b"\0")))

    def set_light(self, kb):
        self.feature(kb, bytes([REPORT, 0xBA, 0xC5, 0xC4, self.light]))

    def hello(self, kb):
        try:
            self.feature(kb, HELLO)
            if self.light is not None:
                self.set_light(kb)
            print(f"{kb.name}: hotkeys switched on")
        except OSError as e:
            print(f"{kb.name}: keyboard did not accept the greeting: {e}")

    def release(self, kb):
        if kb.held is not None:
            self.keys.emit(kb.held, 0)
            kb.held = None

    def report(self, kb, data):
        if len(data) < 2 or data[0] != REPORT:
            return
        code = data[1]
        self.release(kb)
        if code in KEYS:
            kb.held = KEYS[code]
            self.keys.emit(kb.held, 1)
        elif code == BACKLIGHT:
            self.light = ((self.light or 0) + 1) % 4
            try:
                self.set_light(kb)
            except OSError as e:
                print(f"{kb.name}: could not set the keyboard light: {e}")
        elif code not in IGNORED:
            print(f"{kb.name}: hotkey 0x{code:02x} has no action")

    def drop(self, name):
        kb = self.keyboards.pop(name)
        self.release(kb)
        os.close(kb.fd)
        print(f"{name}: gone")

    def scan(self):
        for path in glob.glob("/sys/class/hidraw/hidraw*"):
            name = os.path.basename(path)
            if name in self.keyboards:
                continue
            try:
                with open(path + "/device/uevent") as f:
                    info = dict(l.strip().split("=", 1) for l in f if "=" in l)
                with open(path + "/device/report_descriptor", "rb") as f:
                    descriptor = f.read()
                if tuple(info.get("HID_ID", "").upper().split(":")) not in KEYBOARDS:
                    continue
                if b"\x09\x76\xa1\x01\x85\x5a" not in descriptor:
                    continue                           # not the hotkey part
                if info.get("DRIVER") == "asus":
                    continue                           # the kernel handles it
                fd = os.open("/dev/" + name, os.O_RDWR | os.O_NONBLOCK)
            except OSError:
                continue
            self.keyboards[name] = Keyboard(fd, name)

    def before_sleep(self, *_args):
        """Keyboard light off; hello() brings it back after waking up."""
        for kb in self.keyboards.values():
            try:
                self.feature(kb, bytes([REPORT, 0xBA, 0xC5, 0xC4, 0]))
                print(f"{kb.name}: light off for sleep")
            except OSError as e:
                print(f"{kb.name}: could not switch the light off: {e}")
        if self.light is None:                         # never set by key: low
            self.light = 1

    def after_sleep(self, *_args):
        now = time.monotonic()
        for kb in self.keyboards.values():
            kb.hello_at = [now + 1, now + 3.5]

    def run(self):
        uevents = socket.socket(socket.AF_NETLINK, socket.SOCK_DGRAM, 15)
        uevents.bind((0, 1))
        uevents.setblocking(False)

        def slept():
            return time.clock_gettime(time.CLOCK_BOOTTIME) - time.monotonic()

        asleep, rescan_at = slept(), 0.0
        while True:
            now = time.monotonic()
            if slept() - asleep > 1:                   # back from suspend
                asleep = slept()
                for kb in self.keyboards.values():
                    kb.hello_at = [now + 1, now + 3.5]
            if rescan_at is not None and now >= rescan_at:
                rescan_at = None
                self.scan()
            for kb in self.keyboards.values():
                if kb.hello_at and now >= kb.hello_at[0]:
                    kb.hello_at.pop(0)
                    self.hello(kb)
            due = [kb.hello_at[0] for kb in self.keyboards.values() if kb.hello_at]
            if rescan_at is not None:
                due.append(rescan_at)
            wait = max(0.0, min(due + [now + 5]) - time.monotonic())
            by_fd = {kb.fd: name for name, kb in self.keyboards.items()}
            ready, _, _ = select.select([uevents, *by_fd], [], [], wait)
            for source in ready:
                if source is uevents:
                    try:
                        while True:
                            if b"hidraw" in uevents.recv(65536):
                                rescan_at = time.monotonic() + 0.5
                    except BlockingIOError:
                        pass
                    except OSError:                    # missed some: look again
                        rescan_at = time.monotonic() + 0.5
                    continue
                name = by_fd[source]
                try:
                    data = os.read(source, 256)
                except BlockingIOError:
                    continue
                except OSError:
                    data = b""
                if data:
                    self.report(self.keyboards[name], data)
                else:
                    self.drop(name)


if __name__ == "__main__":
    service = Service(VirtualKeys())
    signal.signal(signal.SIGUSR1, service.before_sleep)    # sent by the
    signal.signal(signal.SIGUSR2, service.after_sleep)     # sleep script
    service.run()
