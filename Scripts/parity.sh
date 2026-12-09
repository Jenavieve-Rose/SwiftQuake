#!/bin/zsh
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Builds the scalar C reference from Quake/WinQuake, checks that it reproduces every pinned
# fixture, then compares its level-spawn traces with `quaketool spawn` (the Phase 3 gate), its
# demo playback with `quaketool replay` (the Phase 4 gate) and its software-rendered
# images with `quaketool render` (the Phase 5 gate) and its local play on e1m1 with
# `quaketool encounter` and `quaketool route` (the Phase 6 gate), and its sound mix with `quaketool mix`
# and its saves with `quaketool save` (Phase 8), and plays mixed Swift/C network sessions over UDP
# with `quaketool netpeer` (Phase 9), and the campaign checkpoints of every id1 and mission-pack
# level with `quaketool campaign` (Phase 10).
# Needs the retail packs (SWIFTQUAKE_DATA or "Game Files/id1"), because the original
# Host_Init reads gfx.wad and default.cfg from them.
set -euo pipefail
root=${0:A:h:h}
python3 "$root/Reference/reproduce.py" "$@"
python3 "$root/Reference/verify_spawn.py" "$@"
python3 "$root/Reference/verify_replay.py" "$@"
python3 "$root/Reference/verify_software.py" "$@"
python3 "$root/Reference/verify_encounter.py" "$@"
python3 "$root/Reference/verify_campaign.py" "$@"
python3 "$root/Reference/verify_mix.py" "$@"
python3 "$root/Reference/verify_save.py" "$@"
python3 "$root/Reference/verify_network.py" "$@"
