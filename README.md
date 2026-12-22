# ASUS Zenbook Duo (UX8406MA) on Ubuntu

Scripts that make the 2024 Zenbook Duo work well with Ubuntu 26.10 and GNOME on
Wayland. Written for and tested on one laptop: model **UX8406MA** with the 3K
screens. Other models may need changes.

## What it does

| Part | Installed by |
|---|---|
| Bottom screen turns off when the keyboard is docked, on when lifted off | `setup-home.sh` |
| Both screens rotate with the laptop while the keyboard is off | `setup-home.sh` |
| Less OLED flicker (light kept high, picture dimmed instead) and warmer evening colours | `setup-home.sh` |
| Touch and pen matched to the right screen | `setup-home.sh` |
| F8 swaps windows between screens, F11 emoji, Fn+F power mode | both setup scripts |
| Brightness, keyboard light, microphone and F12 (Settings) keys | `setup-root.sh` |
| Touchpad ignores your palm while typing | `setup-root.sh` |
| Docked keyboard no longer wakes the laptop; its light goes off in sleep | `setup-root.sh` |
| Automatic brightness keeps working after sleep | `setup-root.sh` |
| Face unlock for the login and lock screens only | `face-unlock.sh` |
| Saved passwords open after a face login, using the TPM chip | `zenbook-keyring` |

## Set up again on a fresh Ubuntu

Download this folder, open a terminal in it, then run:

```sh
sudo sh setup-root.sh
sh setup-home.sh          # without sudo
```

Log out and back in. Then, if you want face unlock:

```sh
sudo bash face-unlock.sh  # installs Howdy, scans and tests your face, then asks
zenbook-keyring setup     # stops the second password box after a face login
```

Face scans and passwords are **not** stored here. You make new ones on each
installation.

## After an Ubuntu upgrade

1. If face unlock stopped working, run `sudo bash face-unlock.sh` again.
2. If keys or screens misbehave, run both setup scripts again.
3. Newer Linux kernels support this keyboard themselves. The special-keys service
   steps aside when that happens.

## Undo

```sh
sudo sh setup-root.sh undo
sudo bash face-unlock.sh undo
zenbook-keyring off
systemctl --user disable --now zenbook-duo.service
gnome-extensions disable zenbook-duo-swap@local
gnome-extensions disable zenbook-duo-eyes@local
```

The F8, F11 and Fn+F shortcuts can be removed in Settings > Keyboard.

## Useful commands

```sh
zenbook-duo                 # list of all commands
zenbook-duo rotation off    # stop the screens rotating
zenbook-duo eyes off        # normal dimming again ("eyes on" to return)
zenbook-pen-test            # draw on both screens to test the pen
sudo python3 key-test.py    # see what each special key sends
```

## Good to know

- Face unlock is a convenience, not extra security. Howdy's authors say it is
  "in no way as secure as a password". Admin commands still need your password.
- `face-unlock.sh` checks every download it makes against a fixed checksum. It
  uses Howdy 3.0.2 and dlib 20.0.1, and does not update itself.
- Eye comfort is a software stand-in for the "OLED Flicker-Free Dimming" setting in
  the ASUS Windows app. The flicker itself has not been measured on Ubuntu. The mouse
  pointer is not dimmed, and screen recordings come out darker while it is on.
- Fn+Esc (Fn-lock) is not supported.

## Credits

- [Howdy](https://github.com/boltgolt/howdy) for face recognition
- [zenbook-duo-2024-ux8406ma-linux](https://github.com/alesya-h/zenbook-duo-2024-ux8406ma-linux)
  for the keyboard light command, touch mapping and palm rejection settings
- The Linux [hid-asus driver](https://github.com/torvalds/linux/blob/master/drivers/hid/hid-asus.c)
  for the special key codes
