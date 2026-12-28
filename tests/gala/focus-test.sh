#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# usage: focus-test.sh <libwingpanel-interface.so> <test-focus> [arguments of it...]
# The test program under a headless gala with the plugin over gala's plugin folder, in a mount namespace of the test's
# own; nothing is installed.
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/common.sh"
plugin=$(readlink -f "$1")
program=$(readlink -f "$2")
shift 2
need bwrap
plugins=$(pkg-config --variable=libdir gala 2>/dev/null || echo /usr/lib64)/gala/plugins
[ -d "$plugins" ] || skip "no gala plugin folder"
bwrap --dev-bind / / true 2>/dev/null || skip "no user namespaces for bwrap"
in_session "$plugin" "$program" "$@"

mkdir "$WINGPANEL_GALA_SESSION/plugins"
cp "$plugin" "$WINGPANEL_GALA_SESSION/plugins/libwingpanel-interface.so"
start_gala bwrap --die-with-parent --dev-bind / / --bind "$WINGPANEL_GALA_SESSION/plugins" "$plugins"
gdbus wait --session --timeout 20 com.oculusdesktop.gala.WingpanelInterface ||
    { cat "$GALA_LOG"; echo "FAIL: the plugin did not load"; exit 1; }
sleep 3
GDK_BACKEND=wayland GSK_RENDERER=cairo "$program" "$@"
