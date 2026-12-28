#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# usage: plugin-test.sh <libwingpanel-interface.so>
# The plugin in a real headless gala: what it tells the panel about the wallpaper under it, as the wallpaper changes.
# The plugin goes over gala's plugin folder in a mount namespace of the test's own; nothing is installed.
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/common.sh"
plugin=$(readlink -f "$1")
need bwrap python3
plugins=$(pkg-config --variable=libdir gala 2>/dev/null || echo /usr/lib64)/gala/plugins
[ -d "$plugins" ] || skip "no gala plugin folder"
bwrap --dev-bind / / true 2>/dev/null || skip "no user namespaces for bwrap"
in_session "$plugin"

work=$WINGPANEL_GALA_SESSION
mkdir "$work/plugins"
cp "$plugin" "$work/plugins/libwingpanel-interface.so"

# Wallpapers as big as the monitor, so that they are not scaled
python3 -I - "$work" <<'PY'
import struct, sys, zlib

def png(path, pixel):
    rows = b"".join(b"\0" + b"".join(bytes(pixel(x, y)) for x in range(1280)) for y in range(800))
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    with open(path, "wb") as out:
        out.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1280, 800, 8, 2, 0, 0, 0))
                  + chunk(b"IDAT", zlib.compress(rows, 1)) + chunk(b"IEND", b""))

work = sys.argv[1]
grey = lambda value: (value, value, value)
png(work + "/black.png", lambda x, y: grey(0))
png(work + "/white.png", lambda x, y: grey(255))
png(work + "/stripes.png", lambda x, y: grey(255 if x % 8 < 4 else 0))
png(work + "/bright-stripes.png", lambda x, y: grey(255 if x % 8 < 4 else 60))
# Only what is under the panel counts
png(work + "/white-top.png", lambda x, y: grey(255 if y < 100 else 0))
PY

wallpaper () {
    gsettings set org.gnome.desktop.background picture-uri "file://$work/$1.png"
    gsettings set org.gnome.desktop.background picture-uri-dark "file://$work/$1.png"
}

gsettings set org.gnome.desktop.background picture-options zoom
wallpaper black
start_gala bwrap --die-with-parent --dev-bind / / --bind "$work/plugins" "$plugins"

name=com.oculusdesktop.gala.WingpanelInterface
path=/com/oculusdesktop/gala/WingpanelInterface
gdbus wait --session --timeout 20 $name || { cat "$GALA_LOG"; echo "FAIL: the plugin did not load"; exit 1; }
gdbus monitor --session --dest $name >"$work/signals" &
sleep 3
gdbus call --session --dest $name --object-path $path --method $name.Initialize 32 >/dev/null
sleep 2

# The states, as in the enum: 0 light, 1 dark, 3 translucent dark, 4 translucent light
reported () {
    sed -n 's/.*StateChanged (\(uint32 \)\?\([0-9]*\),.*/\2/p' "$work/signals" | tr '\n' ' '
}

expected=
failed=0
for step in white:1 black:0 stripes:4 bright-stripes:3 white-top:1 black:0; do
    wallpaper "${step%:*}"
    expected="$expected${step#*:} "
    for _ in $(seq 60); do
        [ "$(reported)" = "$expected" ] && break
        sleep 0.1
    done
    if [ "$(reported)" = "$expected" ]; then
        echo "ok: ${step%:*} is reported as ${step#*:}"
    else
        echo "FAIL: after ${step%:*} the states were '$(reported)', expected '$expected'"
        failed=1
        break
    fi
done

# What the plugin itself complains about, by its source files; gala has complaints of its own without a system bus
files=$(cd "$(dirname "$(readlink -f "$0")")/../../wingpanel-interface" && ls -- *.vala | paste -sd'|')
if grep -E "\(gala:[0-9]+\).*(CRITICAL|ERROR).*: ($files):|Couldn't read the background" "$GALA_LOG"; then
    failed=1
fi
exit $failed
