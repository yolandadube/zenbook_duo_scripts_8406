#!/usr/bin/python3
"""Guided test of the Zenbook Duo special keys.  Run:  sudo python3 key-test.py

Only listens to the Zenbook Duo keyboard while the test runs. Keys do nothing
else meanwhile. Results go to key-test-results.txt. Esc stops the test.
"""
import fcntl
import glob
import os
import select
import struct
import sys
import time

EVENT = struct.Struct("llHHi")
GRAB = 0x40044590
WAIT = 7
NAMES = {1: "Esc", 28: "Enter", 29: "Ctrl", 42: "Shift", 56: "Alt", 125: "Super",
         25: "P", 87: "F11", 88: "F12", 99: "PrintScreen", 113: "mute",
         114: "volume down", 115: "volume up", 142: "sleep", 148: "MyASUS",
         212: "camera", 224: "brightness down", 225: "brightness up",
         227: "switch display", 237: "bluetooth", 247: "airplane mode",
         248: "microphone mute", 431: "display off", 530: "touchpad toggle"}
NAMES.update({58 + n: f"F{n}" for n in range(1, 11)})
STATUS = {0x00, 0x3D, 0xFF}             # not keys


def open_all():
    keys, raw = [], []
    for path in sorted(glob.glob("/sys/class/input/event*")):
        name = open(path + "/device/name").read().strip()
        if ("Zenbook Duo" in name and "Touchpad" not in name and "Mouse" not in name) \
                or name in ("Asus WMI hotkeys", "Intel HID events"):
            fd = os.open("/dev/input/" + os.path.basename(path),
                         os.O_RDONLY | os.O_NONBLOCK)
            keys.append(fd)
    for path in glob.glob("/sys/class/hidraw/hidraw*"):
        info = open(path + "/device/uevent").read().upper()
        rdesc = open(path + "/device/report_descriptor", "rb").read()
        if ("00000B05:00001B2C" in info or "00000B05:00001B2D" in info) \
                and b"\x09\x76\xa1\x01\x85\x5a" in rdesc:
            raw.append(os.open("/dev/" + os.path.basename(path),
                               os.O_RDONLY | os.O_NONBLOCK))
    return keys, raw


def listen(keys, raw, wait):
    """What arrives until things go quiet. -> list of texts"""
    got, end = [], time.monotonic() + wait
    while (left := end - time.monotonic()) > 0:
        for fd in select.select(keys + raw, [], [], left)[0]:
            try:
                data = os.read(fd, 4096)
            except BlockingIOError:
                continue
            new = []
            if fd in raw:
                if len(data) > 1 and data[0] == 0x5A and data[1] not in STATUS:
                    new.append(f"code 0x{data[1]:02x}")
            else:
                for _s, _u, kind, code, value in EVENT.iter_unpack(data):
                    if kind == 1 and value == 1:
                        new.append(NAMES.get(code, f"key {code}"))
            if new:
                got += new
                end = min(end, time.monotonic() + 0.7)
    return got


def main():
    if os.geteuid() != 0:
        sys.exit("Please run with: sudo python3 key-test.py")
    keys, raw = open_all()
    if not raw:
        sys.exit("The Zenbook Duo keyboard was not found. Dock it or connect it first.")
    print("Press each key ONCE when asked. No key or not sure? Just wait.\n"
          "Esc stops the test. Starting in 3 seconds, hands off the keys...\n")
    time.sleep(3)
    for fd in keys:
        fcntl.ioctl(fd, GRAB, 1)
    listen(keys, raw, 0.3)
    steps = [f"F{n}" for n in range(1, 13)] + [f"Fn + F{n}" for n in range(1, 13)] \
        + ["Fn + F", "the key right of F12", "PrintScreen (if it has its own key)"]
    results = []
    for step in steps:
        print(f"  Press {step:38}", end="", flush=True)
        got = listen(keys, raw, WAIT)
        if got == ["Esc"]:
            print("stopped")
            break
        text = " + ".join(got) or "nothing"
        print(text)
        results.append(f"{step}: {text}")
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "key-test-results.txt")
    with open(out, "w") as f:
        f.write("\n".join(results) + "\n")
    os.chmod(out, 0o644)
    print("\nDone. Your keys work normally again.")


if __name__ == "__main__":
    main()
