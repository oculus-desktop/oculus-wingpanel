#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# usage: wayland-test.sh <test-wayland> [arguments of it...]
# The test program under a headless gala.
set -euo pipefail
. "$(dirname "$(readlink -f "$0")")/common.sh"
program=$(readlink -f "$1")
shift
in_session "$program" "$@"

start_gala env
sleep 3
GDK_BACKEND=wayland GSK_RENDERER=cairo "$program" "$@"
