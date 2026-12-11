#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Calibrate vkQuake against WinQuake on id1 (2.0 chunk 11.6, test T11.3).

Both engines run in protocol 15 on the same retail data, clock and random generator, and write the same captures:
the full spawn trace of every id1 map, the e1m1 encounter and the campaign checkpoint of every id1 level. With the
patches in `ledger/` applied (`vkquake-calibrated`), every capture must equal WinQuake's byte for byte: each
difference between the engines is then explained by exactly one entry of `Docs/divergence-ledger.md`.

`--raw` runs the unpatched reference instead and reports what differs, which is how the ledger was found.
"""
import argparse
import difflib
import os
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

from build import HERE as REFERENCE, build as build_winquake  # noqa: E402  (Reference/build.py)
from reproduce import default_data_directory, stage_run_directory  # noqa: E402
from verify_spawn import levels_in, reference_trace  # noqa: E402



def load_vkbuild():
    """`Reference/vkquake/build.py`, loaded under its own name beside `Reference/build.py`."""
    import importlib.util
    spec = importlib.util.spec_from_file_location('vkbuild', HERE / 'build.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


vkbuild = load_vkbuild()


def vk_run(binary, run, mode, arguments, extra_env=None, capture=None, timeout=600):
    """Runs one vkQuake capture mode and returns the capture's bytes."""
    env = {**os.environ, 'QUAKE_REFERENCE_MODE': mode, **(extra_env or {})}
    # -nosound: sound would draw from the game's generator at times set by the audio thread (ledger H7).
    command = ['vkquake', '-basedir', '.', '-nosound', *arguments]
    with (run / f'vk-{mode}.log').open('wb') as log:
        result = subprocess.run(command, executable=binary, cwd=run, env=env, stdout=log, stderr=subprocess.STDOUT,
                                timeout=timeout)
    path = run / 'captures' / capture
    if not path.exists():
        raise SystemExit(f'vkQuake {mode} {arguments} wrote no {capture} (exit {result.returncode}); see {run}/vk-{mode}.log')
    contents = path.read_bytes()
    path.unlink()
    return contents


def vk_spawn(binary, run, level):
    env = {'QUAKE_REFERENCE_MAP': level, 'QUAKE_SPAWN_FIELDS': '1'}
    return vk_run(binary, run, 'spawn', ['-dedicated', '1'], env, 'spawn.txt', timeout=120)


def wq_run(binary, run, mode, arguments, capture):
    with (run / f'wq-{mode}.log').open('wb') as log:
        subprocess.run(['quake-reference', *arguments], executable=binary, cwd=run,
                       env={**os.environ, 'QUAKE_REFERENCE_MODE': mode}, stdout=log, stderr=subprocess.STDOUT,
                       check=True, timeout=600)
    path = run / 'captures' / capture
    contents = path.read_bytes()
    path.unlink()
    return contents


KEEP = None


def compare_quiet(name, expected, actual, failures, names=('WinQuake', 'vkQuake'), lines=12):
    """Prints `match` or the first lines of a diff, and records the name of a capture that differs."""
    if expected == actual:
        print(f'match\t{name}\t{len(expected.splitlines())} lines')
        return
    failures.append(name)
    print(f'DIFFERS\t{name}')
    diff = difflib.unified_diff(expected.decode('latin-1').splitlines(), actual.decode('latin-1').splitlines(),
                                *names, lineterm='', n=0)
    print('\n'.join(list(diff)[:lines]))


def compare(name, winquake, vkquake, failures, lines=12):
    if KEEP:
        for engine, data in (('winquake', winquake), ('vkquake', vkquake)):
            path = KEEP / engine / (name.replace('/', '-') + '.txt')
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
    compare_quiet(name, winquake, vkquake, failures, lines=lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--data', type=Path, default=default_data_directory())
    parser.add_argument('--raw', action='store_true', help='the unpatched reference, to list differences')
    parser.add_argument('--only', choices=['spawn', 'encounter', 'campaign'], help='run one kind of capture')
    parser.add_argument('--maps', help='comma-separated maps instead of every id1 map')
    parser.add_argument('--keep', type=Path, help='write both engines\' captures under this folder')
    arguments = parser.parse_args()
    global KEEP
    KEEP = arguments.keep

    winquake = build_winquake(REFERENCE / 'build')
    vkquake = vkbuild.build('reference' if arguments.raw else 'calibrated')
    failures = []
    with tempfile.TemporaryDirectory(dir=REFERENCE / 'build') as workspace:
        run = Path(workspace)
        stage_run_directory(arguments.data.resolve(), run)
        maps = arguments.maps.split(',') if arguments.maps else sorted(
            set(levels_in(run / 'id1/pak0.pak') + levels_in(run / 'id1/pak1.pak')))
        if arguments.only in (None, 'spawn'):
            for level in maps:
                compare(f'spawn/{level}', reference_trace(winquake, run, 'id1', level, True),
                        vk_spawn(vkquake, run, level), failures)
        if arguments.only in (None, 'encounter'):
            compare('encounter/e1m1', wq_run(winquake, run, 'encounter', ['+map', 'e1m1'], 'encounter.tsv'),
                    vk_run(vkquake, run, 'encounter', ['+map', 'e1m1'], capture='encounter.tsv'), failures)
        if arguments.only in (None, 'campaign'):
            for level in maps:
                if level.startswith(('b_', 'start')) or level in ('end',):
                    continue
                compare(f'campaign/{level}', wq_run(winquake, run, 'campaign', ['+map', level], 'campaign.tsv'),
                        vk_run(vkquake, run, 'campaign', ['+map', level], capture='campaign.tsv'), failures)
    if failures:
        sys.exit(f'{len(failures)} capture(s) differ: {", ".join(failures)}')
    print('Every capture matches WinQuake.')


if __name__ == '__main__':
    main()
