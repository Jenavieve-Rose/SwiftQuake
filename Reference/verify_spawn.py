#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Compare level spawning in the C reference and in `quaketool spawn` (the Phase 3 gate).

For each level the C engine runs SV_SpawnServer in `spawn` mode and writes its trace; quaketool
prints the same format, and the two must be identical byte for byte. The plain `start` trace
(spawned entities and precaches) is the exit gate; the full traces of `start` and the synthetic
`qrefroom` also compare every builtin call, pointer store, saved global, edict field, sign-on
byte and light style. Retail data is hash-checked and linked read-only, as in reproduce.py.
"""
import argparse
import difflib
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from build import HERE, build
from reproduce import PROJECT, default_data_directory, stage_run_directory

# (level, whether the full field trace is compared)
CASES = [('start', False), ('start', True), ('qrefroom', True)]


def build_quaketool():
    subprocess.run(['swift', 'build', '--package-path', PROJECT / 'Engine', '--product', 'quaketool',
                    '--configuration', 'release'], check=True, stdout=subprocess.DEVNULL)
    path = subprocess.check_output(['swift', 'build', '--package-path', PROJECT / 'Engine',
                                    '--configuration', 'release', '--show-bin-path'], text=True).strip()
    return Path(path) / 'quaketool'


def reference_trace(binary, run, level, fields):
    env = {**os.environ, 'QUAKE_REFERENCE_MODE': 'spawn', 'QUAKE_REFERENCE_MAP': level}
    env.pop('QUAKE_SPAWN_FIELDS', None)
    if fields:
        env['QUAKE_SPAWN_FIELDS'] = '1'
    with (run / f'spawn-{level}.log').open('wb') as log:
        subprocess.run(['quake-reference'], executable=binary, cwd=run, env=env,
                       stdout=log, stderr=subprocess.STDOUT, check=True, timeout=120)
    return (run / 'captures/spawn.txt').read_bytes()


def swift_trace(tool, run, level, fields):
    command = [tool, 'spawn', '--data', run / 'id1', '--map', level] + (['--fields'] if fields else [])
    return subprocess.check_output(command)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--data', type=Path, default=default_data_directory(),
                        help='retail id1 directory (default: $SWIFTQUAKE_DATA or Game Files/id1)')
    arguments = parser.parse_args()
    if not (arguments.data / 'pak0.pak').exists() and not (arguments.data / 'PAK0.PAK').exists():
        raise SystemExit(f'No retail data at {arguments.data}; set SWIFTQUAKE_DATA')

    binary = build(HERE / 'build')
    tool = build_quaketool()
    failures = []
    with tempfile.TemporaryDirectory(dir=HERE / 'build') as workspace:
        run = Path(workspace)
        stage_run_directory(arguments.data.resolve(), run)
        for level, fields in CASES:
            expected = reference_trace(binary, run, level, fields)
            actual = swift_trace(tool, run, level, fields)
            kind = 'full' if fields else 'entities and precaches'
            if actual == expected:
                print(f'match\t{level}\t{len(expected.splitlines())} lines ({kind})')
                continue
            failures.append(f'{level} ({kind})')
            print(f'DIFFERS\t{level}\t({kind})')
            diff = difflib.unified_diff(expected.decode('latin-1').splitlines(),
                                        actual.decode('latin-1').splitlines(), 'C', 'Swift', lineterm='')
            print('\n'.join(list(diff)[:80]))
    if failures:
        sys.exit(f'{len(failures)} spawn trace(s) differ: {", ".join(failures)}')
    print(f'All {len(CASES)} spawn traces match the C reference.')


if __name__ == '__main__':
    main()
