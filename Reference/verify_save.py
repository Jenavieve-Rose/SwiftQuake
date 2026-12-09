#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Pass saved games between the C reference and `quaketool save` (the Phase 8 test T8.2).

1. C plays the e1m1 encounter (120 frames forward, firing) and saves `original.sav`.
2. Swift loads that save into a fresh game and saves it again at once (`swift.sav`).
3. C plays the encounter again, loads `swift.sav` and saves it again at once (`imported.sav`).

`original.sav` must match its pinned digest. Swift's save must equal C's apart from the comment line:
loading clears the client, so a save made straight after a load has no level name or kill count. C's
save of the Swift save must equal the Swift save byte for byte. Only digests are pinned: a save holds
text from the retail game.
"""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from build import HERE, build
from reproduce import ENGINE_TESTS, default_data_directory, stage_run_directory
from verify_spawn import build_quaketool

DIGEST = ENGINE_TESTS / 'QuakeHostTests/Fixtures/e1m1-save.sha256'


def run_reference(binary, run, loads):
    env = {**os.environ, 'QUAKE_REFERENCE_MODE': 'encounter', 'QUAKE_SAVE_CHECK': '1'}
    env.pop('QUAKE_ROUTE', None)
    env.pop('QUAKE_LOAD_CHECK', None)
    if loads:
        env['QUAKE_LOAD_CHECK'] = '1'
    name = 'load' if loads else 'save'
    with (run / f'{name}.log').open('wb') as log:
        subprocess.run(['quake-reference', '+map', 'e1m1'], executable=binary, cwd=run, env=env,
                       stdout=log, stderr=subprocess.STDOUT, check=True, timeout=300)
    text = (run / f'{name}.log').read_bytes()
    if b'Host_Error:' in text or b'Sys_Error:' in text:
        raise SystemExit(f'The reference engine failed; see {run / name}.log')


def first_difference(ours, theirs, skip_comment):
    mine, reference = ours.split(b'\n'), theirs.split(b'\n')
    for line, (a, b) in enumerate(zip(mine, reference), 1):
        if a != b and not (skip_comment and line == 2):
            return f'line {line}: Swift {a[:120]!r}, C {b[:120]!r}'
    if len(mine) != len(reference):
        return f'Swift has {len(mine)} lines, C {len(reference)}'
    return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--data', type=Path, default=default_data_directory())
    parser.add_argument('--keep', action='store_true', help='keep the run directory')
    arguments = parser.parse_args()
    binary = build(HERE / 'build')
    tool = build_quaketool()
    run = Path(tempfile.mkdtemp(prefix='swiftquake-save-'))
    try:
        stage_run_directory(arguments.data.resolve(), run)
        saves = run / 'id1'
        run_reference(binary, run, loads=False)
        original = (saves / 'original.sav').read_bytes()
        digest = hashlib.sha256(original).hexdigest()
        pinned = DIGEST.read_text().split()[0]
        if digest != pinned:
            raise SystemExit(f'The C save ({digest}) no longer matches the pinned digest {pinned}')

        swift = run / 'swift'
        swift.mkdir()
        subprocess.run([tool, 'save', '--data', saves, '--load', saves / 'original.sav',
                        '--output', swift / 'swift.sav'], check=True, stdout=subprocess.DEVNULL)
        ours = (swift / 'swift.sav').read_bytes()
        difference = first_difference(ours, original, skip_comment=True)
        if difference:
            raise SystemExit(f'T8.2: Swift did not save the C save back unchanged: {difference}')
        print(f'match\tC save loaded and saved by Swift\t{len(ours.splitlines())} lines')

        shutil.copy(swift / 'swift.sav', saves / 'swift.sav')
        run_reference(binary, run, loads=True)
        imported = (saves / 'imported.sav').read_bytes()
        difference = first_difference(ours, imported, skip_comment=False)
        if difference:
            raise SystemExit(f'T8.2: C did not save the Swift save back unchanged: {difference}')
        print('match\tSwift save loaded and saved by C\tbyte for byte')
        print('T8.2: saves pass between the engines unchanged.')
    finally:
        if arguments.keep:
            print(f'Run directory: {run}')
        else:
            shutil.rmtree(run, ignore_errors=True)


if __name__ == '__main__':
    sys.exit(main())
