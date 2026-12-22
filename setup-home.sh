#!/bin/sh
# Zenbook Duo parts that live in your home folder. Run WITHOUT sudo:
#   sh setup-home.sh
# Safe to run again, for example after an Ubuntu upgrade.
set -eu
[ "$(id -u)" != 0 ] || { echo "Please run this without sudo."; exit 1; }
SRC=$(cd "$(dirname "$0")" && pwd)/home-files
EXTS="zenbook-duo-swap@local zenbook-duo-eyes@local"
mkdir -p ~/.local/bin ~/.config/systemd/user
for f in zenbook-duo zenbook-keyring zenbook-pen-test; do
    install -m 755 "$SRC/$f" ~/.local/bin/$f
done
install -m 644 "$SRC/zenbook-duo.service" ~/.config/systemd/user/
for e in $EXTS; do
    D=~/.local/share/gnome-shell/extensions/$e
    mkdir -p "$D"
    install -m 644 "$SRC/$e/metadata.json" "$SRC/$e/extension.js" "$D/"
done
systemctl --user daemon-reload
systemctl --user enable zenbook-duo.service
systemctl --user restart zenbook-duo.service

# Touch and pen: which panel belongs to which screen
for t in tablet touchscreen; do
    P=org.gnome.desktop.peripherals.$t:/org/gnome/desktop/peripherals/${t}s
    gsettings set $P/04f3:425b/ output "['SDC','0x419d','0x00000000','eDP-1']"
    gsettings set $P/04f3:425a/ output "['SDC','0x419d','0x00000000','eDP-2']"
done

# Warmer screen colours from sunset to sunrise
N=org.gnome.settings-daemon.plugins.color
gsettings set $N night-light-schedule-automatic true
gsettings set $N night-light-temperature 3700
gsettings set $N night-light-enabled true

# Special keys and the add-ons; anything you added yourself is kept
python3 - $EXTS <<'P'
import os
import sys
from gi.repository import Gio
KEYS = "org.gnome.settings-daemon.plugins.media-keys"
BASE = "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/"
home = os.path.expanduser("~/.local/bin/zenbook-duo")
wanted = {
    "zenbook-emoji": ("Emoji and symbols (F11)", "gnome-characters", "XF86Launch2"),
    "zenbook-swap": ("Swap screens (F8)", home + " swap", "XF86Launch3"),
    "zenbook-profile": ("Power mode (Fn+F)", home + " profile", "XF86Launch4"),
}
for key, (name, command, binding) in wanted.items():
    s = Gio.Settings.new_with_path(KEYS + ".custom-keybinding", BASE + key + "/")
    s.set_string("name", name)
    s.set_string("command", command)
    s.set_string("binding", binding)
s = Gio.Settings.new(KEYS)
have = s.get_strv("custom-keybindings")
s.set_strv("custom-keybindings",
           have + [BASE + k + "/" for k in wanted if BASE + k + "/" not in have])
s = Gio.Settings.new("org.gnome.shell")
have = s.get_strv("enabled-extensions")
s.set_strv("enabled-extensions", have + [e for e in sys.argv[1:] if e not in have])
Gio.Settings.sync()
P
echo "Done. Log out and back in once for the swap key and eye comfort."
