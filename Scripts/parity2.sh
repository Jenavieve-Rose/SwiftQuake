#!/bin/zsh
# SPDX-License-Identifier: GPL-2.0-or-later
#
# The 2.0 parity gate against vkQuake 1.37 (Phase 11 onwards). Builds the pinned vkQuake reference and its
# calibrated twin (Reference/vkquake/build.py), checks that the calibrated build equals WinQuake on every spawn,
# the e1m1 encounter and every id1 campaign checkpoint with the divergence ledger applied
# (Reference/vkquake/calibrate.py, T11.3), then checks the oracle's determinism, that dedicated mode never
# creates a Vulkan instance, and Swift classic's spawn of every id1 map against calibrated vkQuake
# (Reference/vkquake/verify_spawn.py, T11.2 and T11.5), then the Phase 12 asset captures against vkQuake
# (Reference/vkquake/verify_assets.py: search paths, T12.1; BSP decode and sidecars, T12.2 and T12.4; images and
# external WADs, T12.5), then Swift extended's spawn and encounter on Dimension of the Past's and The Immortal Lock's
# maps under id1's QuakeC (Reference/vkquake/verify_limits.py, T12.6). Later phases add their extended-profile steps
# here.
# Needs the retail packs (SWIFTQUAKE_DATA or "Game Files/id1"), Homebrew meson, ninja, sdl3 and molten-vk.
set -euo pipefail
root=${0:A:h:h}
python3 "$root/Reference/vkquake/calibrate.py" "$@"
python3 "$root/Reference/vkquake/verify_spawn.py" "$@"
python3 "$root/Reference/vkquake/verify_assets.py" "$@"
python3 "$root/Reference/vkquake/verify_limits.py" "$@"
python3 "$root/Reference/vkquake/verify_profiles.py"
