#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Spawn parity against the vkQuake oracle (2.0 chunk 11.8, tests T11.2 and T11.5).

First the oracle itself is checked (T11.2):

- **Determinism:** two dedicated `spawn e1m1` runs of `vkquake-extended`, the extended profile's oracle, must be
  byte-identical.
- **No Vulkan:** dedicated mode must create no Vulkan instance. `vulkan_probe.c` is built into a dylib and
  inserted with DYLD_INSERT_LIBRARIES. It records every call to vkCreateInstance. A windowed run of the same
  binary is the positive control, showing the probe would see a call if there were one.

Then each id1 map's full spawn trace from `quaketool spawn --fields` (the classic profile) is compared with
`vkquake-calibrated`: vkQuake with the reverts in `ledger/` applied (T11.5). Swift classic and calibrated vkQuake
must be identical byte for byte. Each place where the pristine vkQuake differs is an entry of
`Docs/divergence-ledger.md`, and `calibrate.py` proves the same captures equal WinQuake's.
"""
import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent))

from calibrate import compare_quiet, vk_run, vk_spawn, vkbuild  # noqa: E402
from reproduce import default_data_directory, stage_run_directory  # noqa: E402

import importlib.util  # noqa: E402

_spec = importlib.util.spec_from_file_location('classic_verify_spawn', HERE.parent / 'verify_spawn.py')
classic = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(classic)

PROBE_SOURCE = HERE / 'vulkan_probe.c'


def build_probe():
    """`vulkan_probe.dylib` beside the vkQuake builds, rebuilt when its source is newer."""
    dylib = vkbuild.BUILD / 'vulkan_probe.dylib'
    if not dylib.exists() or dylib.stat().st_mtime < PROBE_SOURCE.stat().st_mtime:
        vkbuild.BUILD.mkdir(parents=True, exist_ok=True)
        subprocess.run(['clang', '-dynamiclib', '-o', dylib, PROBE_SOURCE, '-L/opt/homebrew/opt/molten-vk/lib',
                        '-lMoltenVK'], check=True)
    return dylib


def vulkan_instances(binary, run, probe, mode, arguments, capture, extra_env=None):
    """Runs one capture with the probe inserted; returns how many Vulkan instances were created."""
    log = run / 'vulkan-probe.txt'
    log.unlink(missing_ok=True)
    env = {'DYLD_INSERT_LIBRARIES': str(probe), 'QUAKE_VULKAN_PROBE': str(log), **(extra_env or {})}
    vk_run(binary, run, mode, arguments, env, capture, timeout=300)
    return len(log.read_text().splitlines()) if log.exists() else 0


def check_oracle(run, failures):
    """T11.2: the extended oracle repeats itself exactly and stays off the GPU when dedicated."""
    reference = vkbuild.build('extended')
    first, second = vk_spawn(reference, run, 'e1m1'), vk_spawn(reference, run, 'e1m1')
    if first == second:
        print(f'match\tvkQuake spawn e1m1 twice\t{len(first)} bytes')
    else:
        failures.append('determinism')
        print('DIFFERS\tvkQuake spawn e1m1 twice')
    probe = build_probe()
    spawn_env = {'QUAKE_REFERENCE_MAP': 'e1m1', 'QUAKE_SPAWN_FIELDS': '1'}
    dedicated = vulkan_instances(reference, run, probe, 'spawn', ['-dedicated', '1'], 'spawn.txt', spawn_env)
    windowed = vulkan_instances(reference, run, probe, 'encounter', ['+map', 'e1m1'], 'encounter.tsv')
    print(f'{"match" if dedicated == 0 else "DIFFERS"}\tVulkan instances, dedicated spawn\t{dedicated}')
    print(f'{"match" if windowed > 0 else "DIFFERS"}\tVulkan instances, windowed control\t{windowed}')
    if dedicated != 0:
        failures.append('dedicated mode created a Vulkan instance')
    if windowed == 0:
        failures.append('the probe saw no instance in the windowed control, so it proves nothing')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--data', type=Path, default=default_data_directory(),
                        help='retail id1 directory (default: $SWIFTQUAKE_DATA or Game Files/id1)')
    parser.add_argument('--quick', action='store_true', help='only start and e1m1')
    arguments = parser.parse_args()
    if not (arguments.data / 'pak0.pak').exists() and not (arguments.data / 'PAK0.PAK').exists():
        raise SystemExit(f'No retail data at {arguments.data}; set SWIFTQUAKE_DATA')

    tool = classic.build_quaketool()
    calibrated = vkbuild.build('calibrated')
    failures = []
    with tempfile.TemporaryDirectory(dir=HERE.parent / 'build') as workspace:
        run = Path(workspace)
        stage_run_directory(arguments.data.resolve(), run)
        check_oracle(run, failures)
        levels = ['start', 'e1m1'] if arguments.quick else sorted(
            set(classic.levels_in(run / 'id1/pak0.pak') + classic.levels_in(run / 'id1/pak1.pak')))
        for level in levels:
            swift = classic.swift_trace(tool, run, 'id1', level, True)
            compare_quiet(f'spawn/{level}', vk_spawn(calibrated, run, level), swift, failures,
                          names=('vkQuake calibrated', 'Swift classic'))
    if failures:
        sys.exit(f'{len(failures)} check(s) failed: {", ".join(failures)}')
    print('Swift classic matches calibrated vkQuake on every id1 spawn, and the oracle is deterministic.')


if __name__ == '__main__':
    main()
