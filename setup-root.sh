#!/bin/sh
# Zenbook Duo settings that need admin rights. Undo with: sudo sh setup-root.sh undo
set -eu
[ "$(id -u)" = 0 ] || { echo "Please run with: sudo sh $0"; exit 1; }
QUIRK=/etc/libinput/local-overrides.quirks
RULE=/etc/udev/rules.d/70-zenbook-duo.rules
PROG=/usr/local/lib/zenbook-duo/hotkeys.py
UNIT=/etc/systemd/system/zenbook-duo-hotkeys.service
HOOK=/usr/lib/systemd/system-sleep/zenbook-duo
HERE=$(cd "$(dirname "$0")" && pwd)

if [ "${1:-}" = undo ]; then
    if grep -qs 'ASUS Zenbook Duo Keyboard Touchpad' "$QUIRK"; then rm -f "$QUIRK"; fi
    systemctl disable --now zenbook-duo-hotkeys.service 2>/dev/null || true
    rm -f "$RULE" "$UNIT" "$PROG" "$HOOK"
    systemctl daemon-reload
    udevadm control --reload
    echo "Undone. Log out and back in to finish."
    exit 0
fi

# 1. Palm rejection: tell libinput the touchpad belongs to the keyboard.
if [ -e "$QUIRK" ] && ! grep -q 'ASUS Zenbook Duo Keyboard Touchpad' "$QUIRK"; then
    echo "$QUIRK already exists with other content; not touching it."
else
    mkdir -p /etc/libinput
    cat > "$QUIRK" <<'Q'
[ASUS Zenbook Duo Keyboard Touchpad]
MatchUdevType=touchpad
MatchVendor=0x0B05
MatchName=*ASUS Zenbook Duo Keyboard Touchpad
AttrTPKComboLayout=below
Q
fi

# 2. Keyboard backlight: let the logged-in user reach the keyboard's control
#    interface (number 4 only; normal typing goes through another interface).
cat > "$RULE" <<'R'
SUBSYSTEM=="hidraw", ATTRS{bInterfaceNumber}=="04", ATTRS{modalias}=="usb:v0B05p1B2C*", TAG+="uaccess"
R
udevadm control --reload
udevadm trigger --subsystem-match=hidraw --action=change
udevadm settle

# 3. Special keys (brightness and so on) until the kernel supports them.
install -D -o root -g root -m 644 "$HERE/zenbook-duo-hotkeys.py" "$PROG"
install -D -o root -g root -m 644 "$HERE/zenbook-duo-hotkeys.service" "$UNIT"
systemctl daemon-reload
systemctl enable zenbook-duo-hotkeys.service
systemctl restart zenbook-duo-hotkeys.service

# 4. Sleep: stop the docked keyboard from waking the laptop with the lid closed.
install -D -o root -g root -m 755 "$HERE/zenbook-duo-sleep" "$HOOK"
"$HOOK" setup

sleep 4
systemctl --no-pager --lines=5 status zenbook-duo-hotkeys.service || true
echo "Done. If this is the first time, log out and back in for palm rejection."
