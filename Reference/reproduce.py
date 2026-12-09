#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Build the C reference, run its synthetic capture modes and check the ten pinned fixtures.

The engine still needs the retail packs to start (Host_Init reads gfx.wad and default.cfg),
so they are hash-checked and linked read-only into a private run directory. Nothing is
written into the player's installation.
"""
import argparse
import hashlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from build import HERE, build

PROJECT = HERE.parent
ENGINE_TESTS = PROJECT / 'Engine/Tests'
RETAIL_PACKS = {
    'pak0.pak': '35a9c55e5e5a284a159ad2a62e0e8def23d829561fe2f54eb402dbc0a9a946af',
    'pak1.pak': '94e355836ec42bc464e4cbe794cfb7b5163c6efa1bcc575622bb36475bf1cf30',
}
SYNTHETIC_ROOM = ENGINE_TESTS / 'QuakeAssetsTests/Fixtures/room.bsp'
SYNTHETIC_ROOM_SHA256 = '37e1fa1547330db197c8b23084c38859efabd8c7d785c4d47dc3693e36a00390'
# Inputs to the console trace, copied into the run directory.
CONSOLE_STEPS = ENGINE_TESTS / 'QuakeHostTests/Fixtures/console-steps.txt'
CONSOLE_SCRIPT = ENGINE_TESTS / 'QuakeHostTests/Fixtures/reftrace.cfg'
# Capture name -> pinned copy. room.bsp is the last fixture: the input to the room mode.
PINNED_OUTPUTS = {
    'commands.txt': ENGINE_TESTS / 'QuakeCommandsTests/Fixtures/commands.txt',
    'console.txt': ENGINE_TESTS / 'QuakeHostTests/Fixtures/console.txt',
    'host-time.tsv': ENGINE_TESTS / 'QuakeHostTests/Fixtures/host-time.tsv',
    'room.idx': HERE / 'Fixtures/room.idx',
    'room.pal': HERE / 'Fixtures/room.pal',
    'room.traces.tsv': HERE / 'Fixtures/room.traces.tsv',
    'ramp.idx': HERE / 'Fixtures/ramp.idx',
    'ramp.pal': HERE / 'Fixtures/ramp.pal',
    'wire.tsv': ENGINE_TESTS / 'QuakeNetworkingTests/Fixtures/wire.tsv',
}
MODES = ('host', 'room', 'wire')


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def default_data_directory():
    configured = os.environ.get('SWIFTQUAKE_DATA')
    return Path(configured) if configured else PROJECT.parent / 'Game Files/id1'


def stage_run_directory(data, run):
    files = {path.name.lower(): path for path in data.iterdir() if path.is_file()}
    (run / 'id1/maps').mkdir(parents=True)
    (run / 'captures').mkdir()
    for name, expected in RETAIL_PACKS.items():
        if name not in files or sha256(files[name]) != expected:
            raise SystemExit(f'{name} in {data} is missing or not the registered 1.06 release')
        (run / 'id1' / name).symlink_to(files[name].resolve())
    if sha256(SYNTHETIC_ROOM) != SYNTHETIC_ROOM_SHA256:
        raise SystemExit(f'{SYNTHETIC_ROOM} does not match its pinned digest')
    (run / 'id1/maps/qrefroom.bsp').write_bytes(SYNTHETIC_ROOM.read_bytes())
    (run / 'console-steps.txt').write_bytes(CONSOLE_STEPS.read_bytes())
    (run / 'id1/reftrace.cfg').write_bytes(CONSOLE_SCRIPT.read_bytes())


def capture(binary, run):
    for mode in MODES:
        log_path = run / f'{mode}.log'
        with log_path.open('wb') as log:
            subprocess.run(['quake-reference'], executable=binary, cwd=run,
                           env={**os.environ, 'QUAKE_REFERENCE_MODE': mode},
                           stdout=log, stderr=subprocess.STDOUT, check=True, timeout=90)
        text = log_path.read_bytes()
        if b'Host_Error:' in text or b'Sys_Error:' in text:
            raise SystemExit(f'The reference engine failed in {mode} mode; see {log_path}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--data', type=Path, default=default_data_directory(),
                        help='retail id1 directory (default: $SWIFTQUAKE_DATA or Game Files/id1)')
    parser.add_argument('--pin-new', action='store_true',
                        help='write captures that have no pinned copy yet, instead of failing on them')
    arguments = parser.parse_args()
    if not (arguments.data / 'pak0.pak').exists():
        raise SystemExit(f'No retail data at {arguments.data}; set SWIFTQUAKE_DATA')

    binary = build(HERE / 'build')
    failures = []
    with tempfile.TemporaryDirectory(dir=HERE / 'build') as workspace:
        run = Path(workspace)
        stage_run_directory(arguments.data.resolve(), run)
        capture(binary, run)
        for name, pinned in PINNED_OUTPUTS.items():
            captured = run / 'captures' / name
            if arguments.pin_new and captured.exists() and not pinned.exists():
                pinned.write_bytes(captured.read_bytes())
                print(f'pinned\t{name}\t{pinned.relative_to(PROJECT)}')
            matches = captured.exists() and captured.read_bytes() == pinned.read_bytes()
            print(f'{"match" if matches else "DIFFERS"}\t{name}\t{pinned.relative_to(PROJECT)}')
            if not matches:
                failures.append(name)
    print(f'match\troom.bsp\t{SYNTHETIC_ROOM.relative_to(PROJECT)} (input, digest checked)')
    if failures:
        sys.exit(f'{len(failures)} pinned fixture(s) differ: {", ".join(failures)}')
    print(f'All {len(PINNED_OUTPUTS) + 1} pinned fixtures reproduced.')


if __name__ == '__main__':
    main()
