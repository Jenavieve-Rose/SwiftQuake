#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Compare level spawning in the C reference and in `quaketool spawn` (the Phase 3 and Phase 10 gates).

For each level the C engine runs SV_SpawnServer in `spawn` mode and writes its trace; quaketool
prints the same format, and the two must be identical byte for byte. The plain `start` trace
(spawned entities and precaches) is the Phase 3 exit gate; the full traces also compare every builtin
call, pointer store, saved global, edict field, sign-on byte and light style.

Phase 10 (T10.1, T10.2) adds the full trace of every map in `id1` and, when their folders sit beside
`id1`, every level of the mission packs: `-hipnotic` and `-rogue` load `hipnotic/pak0.pak` or
`rogue/pak0.pak` over `id1` and run that pack's progs. Retail data is hash-checked and linked
read-only, as in reproduce.py.
"""
import argparse
import difflib
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

from build import HERE, build
from reproduce import PROJECT, default_data_directory, sha256, stage_run_directory

# (game, level, whether the full field trace is compared) that always run.
BASE_CASES = [('id1', 'start', False), ('id1', 'start', True), ('id1', 'qrefroom', True)]
# The mission packs' pak0.pak as released, pinned like id1's packs.
MISSION_PACKS = {
    'hipnotic': '5963cc2ab77504de8f2d49df313791fc7155fb2c954589c271d4e172708c7363',
    'rogue': '19309481ebc14cd027cd747798e7d80931d6e02a84370fd2b042b20f9ec67da7',
}


def build_quaketool():
    subprocess.run(['swift', 'build', '--package-path', PROJECT / 'Engine', '--product', 'quaketool',
                    '--configuration', 'release'], check=True, stdout=subprocess.DEVNULL)
    path = subprocess.check_output(['swift', 'build', '--package-path', PROJECT / 'Engine',
                                    '--configuration', 'release', '--show-bin-path'], text=True).strip()
    return Path(path) / 'quaketool'


def levels_in(pack):
    """The maps a pack holds, leaving out the brush models of items (`maps/b_*.bsp`)."""
    data = pack.read_bytes()
    _, offset, length = struct.unpack('<4sii', data[:12])
    names = []
    for index in range(length // 64):
        raw, _, _ = struct.unpack('<56sii', data[offset + index * 64:offset + index * 64 + 64])
        name = raw.split(b'\0')[0].decode('latin-1').lower()
        if name.startswith('maps/') and name.endswith('.bsp') and not name.startswith('maps/b_'):
            names.append(name[5:-4])
    return names


def reference_trace(binary, run, game, level, fields):
    env = {**os.environ, 'QUAKE_REFERENCE_MODE': 'spawn', 'QUAKE_REFERENCE_MAP': level}
    env.pop('QUAKE_SPAWN_FIELDS', None)
    if fields:
        env['QUAKE_SPAWN_FIELDS'] = '1'
    arguments = ['quake-reference'] + ([] if game == 'id1' else [f'-{game}'])
    with (run / f'spawn-{game}-{level}.log').open('wb') as log:
        subprocess.run(arguments, executable=binary, cwd=run, env=env,
                       stdout=log, stderr=subprocess.STDOUT, check=True, timeout=120)
    trace = run / 'captures/spawn.txt'
    contents = trace.read_bytes()
    trace.unlink()
    return contents


def swift_trace(tool, run, game, level, fields):
    command = [tool, 'spawn', '--data', run / 'id1', '--map', level]
    command += ([] if game == 'id1' else ['--game', game]) + (['--fields'] if fields else [])
    return subprocess.check_output(command)


def stage_mission_packs(data, run):
    """Links each mission pack found beside `id1` into the run directory; returns the games staged."""
    staged = []
    for game, expected in MISSION_PACKS.items():
        pack = data.parent / game / 'pak0.pak'
        if not pack.exists():
            print(f'skip\t{game}\tno {pack}')
            continue
        if sha256(pack) != expected:
            raise SystemExit(f'{pack} is not the released mission pack')
        (run / game).mkdir()
        (run / game / 'pak0.pak').symlink_to(pack.resolve())
        staged.append(game)
    return staged


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--data', type=Path, default=default_data_directory(),
                        help='retail id1 directory (default: $SWIFTQUAKE_DATA or Game Files/id1)')
    parser.add_argument('--quick', action='store_true', help='only the Phase 3 traces of start and qrefroom')
    arguments = parser.parse_args()
    if not (arguments.data / 'pak0.pak').exists() and not (arguments.data / 'PAK0.PAK').exists():
        raise SystemExit(f'No retail data at {arguments.data}; set SWIFTQUAKE_DATA')

    binary = build(HERE / 'build')
    tool = build_quaketool()
    failures = []
    with tempfile.TemporaryDirectory(dir=HERE / 'build') as workspace:
        run = Path(workspace)
        data = arguments.data.resolve()
        stage_run_directory(data, run)
        cases = list(BASE_CASES)
        if not arguments.quick:
            id1_levels = sorted(set(levels_in(run / 'id1/pak0.pak') + levels_in(run / 'id1/pak1.pak')))
            cases += [('id1', level, True) for level in id1_levels if level != 'start']
            for game in stage_mission_packs(data, run):
                cases += [(game, level, True) for level in sorted(levels_in(run / game / 'pak0.pak'))]
        for game, level, fields in cases:
            expected = reference_trace(binary, run, game, level, fields)
            actual = swift_trace(tool, run, game, level, fields)
            kind = 'full' if fields else 'entities and precaches'
            if actual == expected:
                print(f'match\t{game}/{level}\t{len(expected.splitlines())} lines ({kind})')
                continue
            failures.append(f'{game}/{level} ({kind})')
            print(f'DIFFERS\t{game}/{level}\t({kind})')
            diff = difflib.unified_diff(expected.decode('latin-1').splitlines(),
                                        actual.decode('latin-1').splitlines(), 'C', 'Swift', lineterm='')
            print('\n'.join(list(diff)[:80]))
    if failures:
        sys.exit(f'{len(failures)} spawn trace(s) differ: {", ".join(failures)}')
    print(f'All {len(cases)} spawn traces match the C reference.')


if __name__ == '__main__':
    main()
