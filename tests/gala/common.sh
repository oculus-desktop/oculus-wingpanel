# SPDX-License-Identifier: GPL-3.0-or-later
# For the tests that need the real shell: a headless gala of their own, on a private bus, never the running desktop's.
# Source it; `need` what else the test uses, then `start_gala NAME [bwrap arguments...]` from inside `in_session`.

skip () {
    echo "SKIP: $*"
    exit 77
}

need () {
    local wanted
    for wanted in "$@"; do
        command -v "$wanted" >/dev/null || skip "$wanted is not installed"
    done
}

# Runs this script again with a session bus and folders of its own, and no system bus
in_session () {
    [ -z "${WINGPANEL_GALA_SESSION:-}" ] || return 0
    need gala dbus-run-session gdbus gsettings
    local root
    root=$(mktemp -d)
    mkdir -m 700 "$root/runtime" "$root/home" "$root/config" "$root/data" "$root/cache"
    local status=0
    env -u DISPLAY -u WAYLAND_DISPLAY WINGPANEL_GALA_SESSION="$root" XDG_RUNTIME_DIR="$root/runtime" \
        HOME="$root/home" XDG_CONFIG_HOME="$root/config" XDG_DATA_HOME="$root/data" XDG_CACHE_HOME="$root/cache" \
        GSETTINGS_BACKEND=keyfile GTK_A11Y=none NO_AT_BRIDGE=1 GDK_DEBUG=no-portals \
        DBUS_SYSTEM_BUS_ADDRESS=unix:path=/nonexistent/system-bus \
        dbus-run-session --config-file="$(dirname "$(readlink -f "$0")")/bus.conf" -- bash "$0" "$@" || status=$?
    rm -rf "$root" 2>/dev/null || true
    exit $status
}

GALA_PID=
stop_gala () {
    [ -z "$GALA_PID" ] || kill -CONT "$GALA_PID" 2>/dev/null || true
    [ -z "$GALA_PID" ] || kill "$GALA_PID" 2>/dev/null || true
    # and what the test itself left running
    local others
    others=$(jobs -p)
    [ -z "$others" ] || kill $others 2>/dev/null || true
    wait 2>/dev/null || true
}

# start_gala <wrapper command...>: GALA_PID, WAYLAND_DISPLAY and GALA_LOG are set once it is up
start_gala () {
    GALA_LOG=$WINGPANEL_GALA_SESSION/gala.log
    "$@" gala --headless --no-x11 --wayland-display=wingpanel-gala --virtual-monitor 1280x800 >"$GALA_LOG" 2>&1 &
    GALA_PID=$!
    trap stop_gala EXIT
    for _ in $(seq 200); do
        [ -S "$XDG_RUNTIME_DIR/wingpanel-gala" ] && break
        kill -0 "$GALA_PID" 2>/dev/null || break
        sleep 0.1
    done
    [ -S "$XDG_RUNTIME_DIR/wingpanel-gala" ] || { tail -5 "$GALA_LOG"; skip "gala cannot run headless here"; }
    export WAYLAND_DISPLAY=wingpanel-gala
}
