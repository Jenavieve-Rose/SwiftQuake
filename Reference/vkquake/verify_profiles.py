#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Profile selection over every installed map (2.0 Phase 12, A12.2).

Each `.bsp` under `maps/` in a game's packs and loose files is loaded the way the host loads a level, through
`quaketool profile`, which prints the line the host logs. Every map of id1, hipnotic and rogue must select the
classic profile. A map of another game that selects extended must give its reasons: the format, the classic check
that failed, the extension builtins its QuakeC calls or the protocol asked for. The counts are printed per game.
"""
import argparse
from pathlib import Path
import struct
import subprocess
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

from reproduce import default_data_directory  # noqa: E402
from verify_spawn import build_quaketool  # noqa: E402

RETAIL = ['id1', 'hipnotic', 'rogue']
MODS = ['dopa', 'ad', 'immortal', 'copper']


def pack_maps(pack):
    data = pack.read_bytes()
    if data[:4] != b'PACK':
        return []
    offset, length = struct.unpack_from('<ii', data, 4)
    names = []
    for entry in range(length // 64):
        name = data[offset + entry * 64:offset + entry * 64 + 56].split(b'\0')[0].decode('latin-1')
        names.append(name)
    return names


def game_maps(folder):
    names = set()
    for pack in sorted(folder.iterdir()):
        if pack.suffix.lower() == '.pak':
            names.update(pack_maps(pack))
    loose = folder / 'maps'
    if loose.is_dir():
        names.update(f'maps/{path.name}' for path in loose.iterdir())
    return sorted({name[5:-4] for name in names
                   if name.lower().startswith('maps/') and name.lower().endswith('.bsp') and '/' not in name[5:]})


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--data', type=Path, default=default_data_directory(),
                        help='retail id1 directory (default: $SWIFTQUAKE_DATA or Game Files/id1)')
    arguments = parser.parse_args()
    data = arguments.data.resolve()
    tool = build_quaketool()
    failures = []
    for game in RETAIL + MODS:
        folder = data if game == 'id1' else data.parent / game
        if not folder.is_dir():
            print(f'skip\t{game}\tnot installed')
            continue
        counts = {'classic': 0, 'extended': 0}
        for level in game_maps(folder):
            command = [tool, 'profile', '--data', data, '--map', level]
            if game != 'id1':
                command += ['--game', game]
            result = subprocess.run(command, capture_output=True, text=True, encoding='latin-1')
            output = result.stdout + result.stderr
            profile = 'extended' if 'profile extended' in output else 'classic' if 'profile classic' in output else None
            if profile is None:
                failures.append(f'{game}/{level}')
                print(f'FAIL\t{game}/{level}\tno profile: {output.strip()[:200]}')
                continue
            counts[profile] += 1
            if game in RETAIL and profile != 'classic':
                failures.append(f'{game}/{level}')
                print(f'FAIL\t{game}/{level}\tselects extended')
            elif profile == 'extended' and len(result.stdout.strip().split('\t')) < 4:
                failures.append(f'{game}/{level}')
                print(f'FAIL\t{game}/{level}\textended without a logged reason: {output.strip()[:200]}')
        print(f'{game}\t{counts["classic"]} classic\t{counts["extended"]} extended')
    if failures:
        sys.exit(f'{len(failures)} map(s) failed: {", ".join(failures[:10])}')
    print('Every retail map selects classic; every extended selection is logged with its reason.')


if __name__ == '__main__':
    main()
