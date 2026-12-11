#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Extended limits against the vkQuake oracle (2.0 Phase 12, T12.6 and T12.7).

The levels of Dimension of the Past and The Immortal Lock outgrow WinQuake's limits: more entities, models, sounds
and sign-on bytes than a classic engine holds. Their maps are staged in a game folder of their own with no
`progs.dat`, so both engines run them under id1's QuakeC, and `quaketool` runs them under the extended profile.

- **spawn:** each level's full spawn trace (`quaketool spawn --fields --profile extended`) must equal
  `vkquake-extended`'s `spawn` capture byte for byte: every builtin call, saved global and field of every entity,
  the sign-on, the statics and ambient sounds vkQuake queues for prespawn (ledger L04), and vkQuake's engine
  fields such as `alpha` and `scale` (L02).
- **encounter:** each level with an `info_player_start` is played locally for 120 frames, running forward and
  firing from the 61st (`quaketool encounter --profile extended`), and the table must equal vkQuake's. This pins
  the random numbers vkQuake's particle system draws every rendered frame (L16) and its double-precision plane
  distances (L13). A level without a player start (The Immortal Lock's `spinny` test room) stops in id1's
  `SelectSpawnPoint` in both engines and is spawned only.

- **undrawn (T12.7):** along the same encounter `quaketool undrawn` draws, every tenth frame, the player's view
  and the level alone facing the four compass points through the software renderer, at 320 by 200 and 1600 by
  1200. No face, brush piece or span may be dropped for a full pool, and no pixel may be left undrawn in either
  mode: the extended profile closes the one-pixel seams WinQuake's rasterizer leaves between faces at high
  resolutions (owner ruling D-35), which classic keeps. A control view from far outside the level must count every
  pixel, so the counter is known to see what it should.

A mod that is not installed beside `id1` is skipped with a note.
"""
import argparse
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent))

from calibrate import compare_quiet, vk_run, vkbuild  # noqa: E402
from reproduce import default_data_directory, stage_run_directory  # noqa: E402
from verify_spawn import build_quaketool  # noqa: E402

GAME = 'limits'  # the staged folder: maps only, so id1's progs.dat runs them
QUICK = ['e5m1']


def check_undrawn(level, table, failures):
    problems = []
    for line in table.decode().splitlines():
        fields = line.split('\t')
        if fields[1] == 'pools':
            continue
        frame, view, mode, undrawn, refused = fields[1], fields[2], fields[3], int(fields[4]), int(fields[5])
        width, height = (int(n) for n in mode.split('x'))
        if view == 'outside':
            if undrawn < width * (height - 48):
                problems.append(f'{frame}/{mode} control counted only {undrawn}')
            continue
        if refused or undrawn:
            problems.append(f'{frame}/{view}/{mode}: {undrawn} undrawn, {refused} refused')
    if problems:
        failures.append(f'undrawn/{level}')
        print(f'FAIL\tundrawn/{level}\t' + '; '.join(problems[:5]))
    else:
        print(f'match\tundrawn/{level}')


def pack_entries(pack):
    data = pack.read_bytes()
    _, offset, length = struct.unpack('<4sii', data[:12])
    for index in range(length // 64):
        name, position, size = struct.unpack_from('<56sii', data, offset + index * 64)
        yield name.split(b'\0')[0].decode('latin-1'), data[position:position + size]


def stage_maps(mods, target):
    """Copies dopa's maps and lit files out of its pack and links The Immortal Lock's; returns the level names."""
    maps = target / 'maps'
    maps.mkdir(parents=True)
    dopa = mods / 'dopa/pak0.pak'
    if dopa.exists():
        for name, contents in pack_entries(dopa):
            if name.startswith('maps/') and name.endswith(('.bsp', '.lit')):
                (target / name).write_bytes(contents)
    else:
        print(f'skip\tdopa\tno {dopa}')
    immortal = mods / 'immortal/maps'
    if immortal.is_dir():
        for path in sorted(immortal.iterdir()):
            if path.suffix in ('.bsp', '.lit') and not (maps / path.name).exists():
                (maps / path.name).symlink_to(path.resolve())
    else:
        print(f'skip\timmortal\tno {immortal}')
    return sorted(path.stem for path in maps.glob('*.bsp'))


def has_player_start(path):
    data = path.read_bytes()
    offset, length = struct.unpack_from('<ii', data, 4)
    return b'info_player_start' in data[offset:offset + length]


def swift(tool, run, command, level, *options):
    return subprocess.check_output([tool, command, '--data', run / 'id1', '--game', GAME, '--map', level,
                                    '--profile', 'extended', *options])


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--data', type=Path, default=default_data_directory(),
                        help='retail id1 directory (default: $SWIFTQUAKE_DATA or Game Files/id1)')
    parser.add_argument('--quick', action='store_true', help=f'only {", ".join(QUICK)}')
    parser.add_argument('--only', choices=['spawn', 'encounter', 'undrawn'], help='run one kind of capture')
    arguments = parser.parse_args()
    if not (arguments.data / 'pak0.pak').exists() and not (arguments.data / 'PAK0.PAK').exists():
        raise SystemExit(f'No retail data at {arguments.data}; set SWIFTQUAKE_DATA')

    tool = build_quaketool()
    oracle = vkbuild.build('extended')
    failures = []
    with tempfile.TemporaryDirectory(dir=HERE.parent / 'build') as workspace:
        run = Path(workspace)
        stage_run_directory(arguments.data.resolve(), run)
        levels = stage_maps(arguments.data.resolve().parent, run / GAME)
        if arguments.quick:
            levels = [level for level in levels if level in QUICK]
        if not levels:
            raise SystemExit('No dopa or immortal maps are installed beside id1')
        for level in levels:
            if arguments.only in (None, 'spawn'):
                expected = vk_run(oracle, run, 'spawn', ['-dedicated', '1', '-game', GAME],
                                  {'QUAKE_REFERENCE_MAP': level, 'QUAKE_SPAWN_FIELDS': '1'}, 'spawn.txt', timeout=1200)
                compare_quiet(f'spawn/{level}', expected, swift(tool, run, 'spawn', level, '--fields'), failures,
                              names=('vkQuake extended', 'Swift extended'))
            if arguments.only in (None, 'encounter', 'undrawn') and not has_player_start(
                    run / GAME / 'maps' / f'{level}.bsp'):
                print(f'skip\tencounter/{level}\tno info_player_start')
                continue
            if arguments.only in (None, 'undrawn'):
                check_undrawn(level, swift(tool, run, 'undrawn', level), failures)
            if arguments.only in (None, 'encounter'):
                expected = vk_run(oracle, run, 'encounter', ['-game', GAME, '+map', level], capture='encounter.tsv',
                                  timeout=1200)
                compare_quiet(f'encounter/{level}', expected, swift(tool, run, 'encounter', level), failures,
                              names=('vkQuake extended', 'Swift extended'))
    if failures:
        sys.exit(f'{len(failures)} check(s) failed: {", ".join(failures)}')
    print('Swift extended matches vkQuake on every limits spawn and encounter, and draws every level whole.')


if __name__ == '__main__':
    main()
