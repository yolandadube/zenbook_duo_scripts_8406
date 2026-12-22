#!/bin/bash
# Face unlock (Howdy 3.0.2) for the login and lock screens only.
#
#   sudo bash face-unlock.sh          install, scan, test, then ask to switch on
#   sudo bash face-unlock.sh scan     add another scan
#   sudo bash face-unlock.sh glasses  add two scans with glasses on, then test
#   sudo bash face-unlock.sh test     check that your face is recognised
#   sudo bash face-unlock.sh on|off   connect/disconnect the login screen
#   sudo bash face-unlock.sh undo     remove everything, face scans included
#
# Your password keeps working in every case.
set -euo pipefail
umask 022
[ "$(id -u)" = 0 ] || { echo "Please run with: sudo bash $0"; exit 1; }
FACE_USER=${SUDO_USER:-}
if [ -z "$FACE_USER" ] || [ "$FACE_USER" = root ]; then
    echo "Please start this from your own account with sudo."; exit 1
fi

HOWDY=/lib/security/howdy
CONF=/etc/howdy
PAM=${PAM_FILE:-/etc/pam.d/gdm-password}
BACKUP=/var/backups/gdm-password.before-face-unlock
MARK="# face-unlock (zenbook-duo-setup)"
RULE="auth	sufficient	/lib/security/howdy/pam_howdy.so"
CAMERA=/dev/v4l/by-path/pci-0000:00:14.0-usb-0:9:1.2-video-index0
GH=https://github.com

fetch() {   # address, sha256, destination
    wget -q --show-progress --tries 5 -O "$3" "$1"
    echo "$2  $3" | sha256sum -c --quiet - || {
        echo "This download is not the file that was checked. Stopping."; exit 1; }
}

install_all() {
    echo "== 1/4 Installing what Howdy needs (about 160 packages)"
    apt-get update
    apt-get install -y --no-install-recommends \
        wget bzip2 build-essential cmake python3-dev python3-pip python3-setuptools \
        python3-wheel python3-packaging python3-numpy python3-opencv \
        libopenblas-dev libinireader0 libevdev2

    TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
    echo "== 2/4 Downloading Howdy and the face recognition data"
    fetch "$GH/boltgolt/howdy/releases/download/v3.0.2/howdy_3.0.2_amd64.deb" \
        6c48fea3e231bb2a397169fe817a13295ac515e56e51a6df341cfdd4f1822d47 "$TMP/howdy.deb"
    fetch https://files.pythonhosted.org/packages/25/1e/17570a07f9db19014f5df9cc5de2b4acfb47834e9921e019372b51d7cc03/dlib-20.0.1.tar.gz \
        7cb2a09467de032332c743bc967007f016598c66c9c9ebc54a5b66d3d9e46d54 "$TMP/dlib-20.0.1.tar.gz"
    M=$GH/davisking/dlib-models/raw/master
    fetch $M/shape_predictor_5_face_landmarks.dat.bz2 \
        6e787bbebf5c9efdb793f6cd1f023230c4413306605f24f299f12869f95aa472 "$TMP/shape_predictor_5_face_landmarks.dat.bz2"
    fetch $M/mmod_human_face_detector.dat.bz2 \
        db9e9e40f092c118d5eb3e643935b216838170793559515541c56a2b50d9fc84 "$TMP/mmod_human_face_detector.dat.bz2"
    fetch $M/dlib_face_recognition_resnet_model_v1.dat.bz2 \
        abb1f61041e434465855ce81c2bd546e830d28bcbed8d27ffbe5bb408b11553a "$TMP/dlib_face_recognition_resnet_model_v1.dat.bz2"

    echo "== 3/4 Building the face recognition library (takes several minutes, fans may spin up)"
    if ! python3 -m pip install --no-build-isolation --no-deps --no-cache-dir \
            --root-user-action=ignore --target "$TMP/lib" "$TMP/dlib-20.0.1.tar.gz" \
            >"$TMP/build.log" 2>&1; then
        cp "$TMP/build.log" /var/log/face-unlock-build.log
        chmod 644 /var/log/face-unlock-build.log
        echo "The build failed. Nothing about your login was changed."
        echo "Details: /var/log/face-unlock-build.log"; exit 1
    fi
    PYTHONPATH="$TMP/lib" python3 -c 'import dlib, cv2; dlib.get_frontal_face_detector()'

    # Unpacked by hand on purpose: the normal installer would switch face
    # unlock on for every password prompt, admin commands included.
    dpkg-deb -x "$TMP/howdy.deb" "$TMP/pkg"
    mkdir -p "$HOWDY" "$CONF/dlib-data" "$CONF/models"
    cp -r "$TMP/pkg/lib/security/howdy/." "$HOWDY/"
    cp -r "$TMP/lib/." "$HOWDY/"            # library stays in Howdy's folder
    [ -e "$CONF/config.ini" ] || cp "$TMP/pkg/etc/howdy/config.ini" "$CONF/config.ini"
    bunzip2 "$TMP"/*.dat.bz2
    cp "$TMP"/*.dat "$CONF/dlib-data/"
    install -m 755 "$TMP/pkg/usr/bin/howdy" /usr/local/bin/howdy
    sed -i -e "s|^device_path = .*|device_path = $CAMERA|" \
           -e "s|^detection_notice = .*|detection_notice = true|" \
           -e "s|^dark_threshold = .*|dark_threshold = 90|" "$CONF/config.ini"
    chown -R root:root "$HOWDY" "$CONF"
    chmod -R u=rwX,go=rX "$HOWDY" "$CONF"
    chmod 700 "$CONF/models"                # face scans: readable by root only
}

scan() {
    read -rp "Look at the camera and press Enter to scan ($1)... " _
    until howdy -U "$FACE_USER" -y add "$1"; do
        read -rp "No luck. Face the camera, about an arm's length away. Enter = retry, q = stop: " a
        [ "$a" != q ] || exit 1
    done
    chmod 600 "$CONF"/models/*.dat
}

recognised() {
    local code=0
    /usr/bin/python3 "$HOWDY/compare.py" "$FACE_USER" || code=$?
    case $code in
        0)  echo "Recognised you."; return 0 ;;
        10) echo "No face scans saved yet." ;;
        11) echo "Did not recognise you in time." ;;
        13) echo "The picture was too dark." ;;
        14) echo "Could not use the infrared camera." ;;
        *)  echo "The test failed (code $code)." ;;
    esac
    return 1
}

passes() {
    local good=0 i
    for i in 1 2 3; do
        read -rp "Test $i of 3: look at the screen as usual and press Enter... " _
        if recognised; then good=$((good + 1)); fi
    done
    echo "Recognised $good out of 3 times."
    [ "$good" -ge 2 ]
}

switch_off() {
    if grep -qF "$MARK" "$PAM"; then
        sed -i "\|^$MARK\$|,+1d" "$PAM"
    fi
}

switch_on() {
    [ -e "$HOWDY/pam_howdy.so" ] || { echo "Howdy is not installed yet."; exit 1; }
    if grep -qF "$MARK" "$PAM"; then echo "Already on."; return; fi
    [ "$(grep -c '^@include common-auth$' "$PAM")" = 1 ] || {
        echo "The login settings look different than expected; not touching them."; exit 1; }
    cp -p "$PAM" "$BACKUP"
    # Before the password step. "sufficient": a match lets you in, anything
    # else (no match, no camera, an error) simply goes on to the password.
    sed -i "s|^@include common-auth\$|$MARK\n$RULE\n&|" "$PAM"
    echo "Face unlock is ON for the login and lock screens."
}

case "${1:-setup}" in
    setup)
        install_all
        echo "== 4/4 Scanning your face three times"
        howdy -U "$FACE_USER" -y clear >/dev/null 2>&1 || true
        scan "straight ahead"
        scan "head turned slightly"
        scan "leaning back a little"
        if passes; then
            read -rp "Switch face unlock on for the login and lock screens? [y/N] " a
            case $a in [yY]*) switch_on ;; *) echo "Left off. Later: sudo bash $0 on" ;; esac
        else
            echo "Not reliable enough yet, so your login was not changed."
            echo "Add scans with: sudo bash $0 scan   then: sudo bash $0 test"
        fi ;;
    scan) scan "extra scan" ;;
    glasses)
        echo "Put your glasses on. This adds to your existing scans."
        scan "glasses, straight ahead"
        scan "glasses, chin down a bit"
        echo "Now testing. Keep your glasses on."
        passes || echo "Try again with: sudo bash $0 glasses" ;;
    test) passes ;;
    on)   passes && switch_on ;;
    off)  switch_off; echo "Face unlock is OFF. Your password works as before." ;;
    undo)
        switch_off
        rm -rf /lib/security/howdy /etc/howdy /var/log/howdy
        rm -f /usr/local/bin/howdy /var/log/face-unlock-build.log
        rmdir /lib/security 2>/dev/null || true
        echo "Removed, face scans included. The Ubuntu packages it used were left installed." ;;
    *) sed -n '2,12s/^# \{0,1\}//p' "$0"; exit 1 ;;
esac
