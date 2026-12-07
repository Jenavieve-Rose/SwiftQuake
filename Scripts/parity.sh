#!/bin/zsh
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Builds the scalar C reference from Quake/WinQuake and checks that it reproduces every pinned
# fixture. Needs the retail packs (SWIFTQUAKE_DATA or "Game Files/id1"), because the original
# Host_Init reads gfx.wad and default.cfg from them.
set -euo pipefail
root=${0:A:h:h}
exec python3 "$root/Reference/reproduce.py" "$@"
