#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Compare the campaign checkpoints of every level in the C reference and in `quaketool campaign` (10.1, T10.1).

For each map of id1, and of Hipnotic and Rogue when their folders sit beside id1, both engines start a game with
`+map <name>` in capture.c's `campaign` mode: sign on, god mode, then the player is moved into each
trigger_secret, each item_sigil and the level's first trigger_changelevel, 20 frames apiece, and fire is pressed
through the intermission that follows. A row after each step records the secrets found, the server flags (the
runes), the intermission kind (scoreboard, finale or cutscene) and the level that follows.

The C tables are pinned in QuakeHostTests/Fixtures/campaign-v1.tsv, one block per level, so the Swift test
suite replays the same checkpoints. `--pin` rewrites the fixture from the C reference.
"""
import argparse
import difflib
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from build import HERE, build
from reproduce import ENGINE_TESTS, default_data_directory, stage_run_directory
from verify_spawn import build_quaketool, levels_in, stage_mission_packs

FIXTURE = ENGINE_TESTS / 'QuakeHostTests/Fixtures/campaign-v1.tsv'
HEADER = '# SwiftQuake campaign checkpoints, version 1: C reference capture.c campaign mode\n'


def reference_table(binary, run, game, level):
    env = {**os.environ, 'QUAKE_REFERENCE_MODE': 'campaign'}
    arguments = ['quake-reference'] + ([] if game == 'id1' else [f'-{game}']) + ['+map', level]
    with (run / f'campaign-{game}-{level}.log').open('wb') as log:
        subprocess.run(arguments, executable=binary, cwd=run, env=env,
                       stdout=log, stderr=subprocess.STDOUT, check=True, timeout=300)
    capture = run / 'captures/campaign.tsv'
    table = capture.read_text(encoding='latin-1')
    capture.unlink()
    return table


def swift_table(tool, run, game, level):
    command = [tool, 'campaign', '--data', run / 'id1', '--map', level]
    command += [] if game == 'id1' else ['--game', game]
    return subprocess.check_output(command).decode('latin-1')


def block(game, level, table):
    return f'== {game} {level}\n{table}'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--data', type=Path, default=default_data_directory(),
                        help='retail id1 directory (default: $SWIFTQUAKE_DATA or Game Files/id1)')
    parser.add_argument('--pin', action='store_true', help='rewrite the pinned fixture from the C reference')
    arguments = parser.parse_args()
    if not (arguments.data / 'pak0.pak').exists() and not (arguments.data / 'PAK0.PAK').exists():
        raise SystemExit(f'No retail data at {arguments.data}; set SWIFTQUAKE_DATA')

    binary = build(HERE / 'build')
    tool = build_quaketool()
    failures = []
    reference = HEADER
    with tempfile.TemporaryDirectory(dir=HERE / 'build') as workspace:
        run = Path(workspace)
        data = arguments.data.resolve()
        stage_run_directory(data, run)
        levels = sorted(set(levels_in(run / 'id1/pak0.pak') + levels_in(run / 'id1/pak1.pak')))
        cases = [('id1', level) for level in levels]
        for game in stage_mission_packs(data, run):
            cases += [(game, level) for level in sorted(levels_in(run / game / 'pak0.pak'))]
        for game, level in cases:
            expected = reference_table(binary, run, game, level)
            reference += block(game, level, expected)
            actual = swift_table(tool, run, game, level)
            steps = len(expected.splitlines()) - 1
            if actual == expected:
                last = expected.splitlines()[-1].split('\t')
                print(f'match\t{game}/{level}\t{steps} steps, ends on {last[7]} (intermission {last[6]})')
                continue
            failures.append(f'{game}/{level}')
            print(f'DIFFERS\t{game}/{level}')
            print('\n'.join(difflib.unified_diff(expected.splitlines(), actual.splitlines(), 'C', 'Swift',
                                                 lineterm='')))
    if arguments.pin:
        FIXTURE.write_text(reference, encoding='latin-1')
        print(f'Pinned {len(cases)} levels in {FIXTURE.name}')
    elif FIXTURE.exists() and FIXTURE.read_text(encoding='latin-1') != reference:
        failures.append(f'the C reference no longer reproduces {FIXTURE.name}')
    if failures:
        sys.exit(f'{len(failures)} campaign checkpoint(s) differ: {", ".join(failures)}')
    print(f'All {len(cases)} campaign checkpoints match the C reference.')


if __name__ == '__main__':
    main()
