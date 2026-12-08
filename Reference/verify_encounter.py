#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Compare local play on e1m1 in the C reference and in `quaketool` (the Phase 6 gate, T6.4–T6.6).

Both engines start a retail game with `+map e1m1` and run 60 host frames a second with the server,
client and loopback connection in one process:

* encounter: 120 signed-on frames running forward, firing from the 61st (T6.4);
* route: the waypoint table `e1m1-route.tsv` walked to the exit, every button and the exit
  recorded on first touch (T6.5), until the player is on e1m2 (T6.6).

The C captures must reproduce the copies pinned in QuakeHostTests/Fixtures exactly, and the Swift
tables must match them: the same rows, text and integers, positions within 1/32 unit.
"""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from build import HERE, build
from reproduce import ENGINE_TESTS, default_data_directory, stage_run_directory
from verify_spawn import build_quaketool

FIXTURES = ENGINE_TESTS / 'QuakeHostTests/Fixtures'
ROUTE = FIXTURES / 'e1m1-route.tsv'
# Capture name -> pinned copy.
PINNED = {
    'encounter.tsv': FIXTURES / 'e1m1-encounter.tsv',
    'route.tsv': FIXTURES / 'e1m1-route-trace.tsv',
    'contacts.tsv': FIXTURES / 'e1m1-contacts.tsv',
}
UNIT = 1 / 32


class Mismatch(Exception):
    pass


def compare_tables(swift, c, name):
    """Rows must agree in count and text; numbers that differ must be within 1/32."""
    ours, theirs = swift.splitlines(), c.splitlines()
    if len(ours) != len(theirs):
        raise Mismatch(f'{name}: Swift has {len(ours)} rows, C {len(theirs)}')
    largest = 0.0
    for line, (mine, reference) in enumerate(zip(ours, theirs), 1):
        cells, expected = mine.split('\t'), reference.split('\t')
        if len(cells) != len(expected):
            raise Mismatch(f'{name} line {line}: Swift {mine!r}, C {reference!r}')
        for cell, wanted in zip(cells, expected):
            if cell == wanted:
                continue
            try:
                difference = abs(float(cell) - float(wanted))
            except ValueError:
                raise Mismatch(f'{name} line {line}: Swift {mine!r}, C {reference!r}') from None
            if '.' not in cell + wanted or difference > UNIT:
                raise Mismatch(f'{name} line {line}: Swift {mine!r}, C {reference!r}')
            largest = max(largest, difference)
    return largest


def run_reference(binary, run, route):
    env = {**os.environ, 'QUAKE_REFERENCE_MODE': 'encounter'}
    env.pop('QUAKE_ROUTE', None)
    if route:
        env['QUAKE_ROUTE'] = str(route)
    name = 'route' if route else 'encounter'
    with (run / f'{name}.log').open('wb') as log:
        subprocess.run(['quake-reference', '+map', 'e1m1'], executable=binary, cwd=run, env=env,
                       stdout=log, stderr=subprocess.STDOUT, check=True, timeout=300)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--data', type=Path, default=default_data_directory(),
                        help='retail id1 directory (default: $SWIFTQUAKE_DATA or Game Files/id1)')
    arguments = parser.parse_args()
    if not (arguments.data / 'pak0.pak').exists() and not (arguments.data / 'PAK0.PAK').exists():
        raise SystemExit(f'No retail data at {arguments.data}; set SWIFTQUAKE_DATA')

    binary = build(HERE / 'build')
    tool = build_quaketool()
    with tempfile.TemporaryDirectory(dir=HERE / 'build') as workspace:
        run = Path(workspace)
        stage_run_directory(arguments.data.resolve(), run)
        shutil.copy(ROUTE, run / 'route-input.tsv')
        run_reference(binary, run, None)
        run_reference(binary, run, run / 'route-input.tsv')
        captures = run / 'captures'
        for name, pinned in PINNED.items():
            if (captures / name).read_bytes() != pinned.read_bytes():
                sys.exit(f'The C reference no longer reproduces {pinned.name}')
        print(f'C reproduces the {len(PINNED)} pinned e1m1 captures.')

        swift = run / 'swift'
        encounter = subprocess.check_output([tool, 'encounter', '--data', run / 'id1'], text=True)
        subprocess.run([tool, 'route', '--data', run / 'id1', '--route', ROUTE, '--out', swift], check=True)
        try:
            largest = compare_tables(encounter, (captures / 'encounter.tsv').read_text(), 'encounter')
            print(f'match\tencounter\t120 frames, largest difference {largest:g} units')
            largest = compare_tables((swift / 'route.tsv').read_text(),
                                     (captures / 'route.tsv').read_text(), 'route')
            rows = len((captures / 'route.tsv').read_text().splitlines()) - 1
            print(f'match\troute\t{rows} frames, largest difference {largest:g} units')
            if (swift / 'contacts.tsv').read_text() != (captures / 'contacts.tsv').read_text():
                raise Mismatch('contacts: the buttons and exit were touched in a different order')
            print('match\tcontacts\tbuttons 13, 25, 63, 61, 62 and exit 144')
        except Mismatch as mismatch:
            sys.exit(f'DIFFERS\t{mismatch}')
    print('Local play on e1m1 matches the C reference.')


if __name__ == '__main__':
    main()
