#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Compare demo playback in the C reference and in `quaketool replay` (the Phase 4 gate, T4.8).

Each retail demo is played in both engines at 60 host frames a second, at normal pace and as a timedemo.
The complete opcode trace (every record's host frame and size, every message's byte range and command)
must match exactly. At frames 32, 128 and 256 the client state must match: entity numbers, models,
frames and skins, HUD stats, light styles, palette, random generator state and particle colours exactly;
positions within 1/32 unit, angles within 0.1 degree, the interpolation fraction within 0.000001.
"""
import argparse
import csv
import itertools
import json
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from build import HERE, build
from reproduce import default_data_directory, stage_run_directory
from verify_spawn import build_quaketool

DEMOS = ('demo1', 'demo2', 'demo3')
MODES = (('playdemo', []), ('timedemo', ['--timedemo']))
CHECKPOINTS = (32, 128, 256)
UNIT, DEGREE = 1 / 32, 0.1


class Mismatch(Exception):
    pass


def normalized_c_trace(path):
    """C logs each command's start offset; a command ends where the next starts or where its record ends."""
    pending, size = None, 0
    with path.open() as trace:
        for line in trace:
            fields = line.split()
            if fields[0] == 'P':
                if pending:
                    yield f'{pending[0]} {size} {pending[1]}'
                pending, size = None, int(fields[3])
                yield line.rstrip()
            else:
                if pending:
                    yield f'{pending[0]} {fields[0]} {pending[1]}'
                pending = fields
    if pending:
        yield f'{pending[0]} {size} {pending[1]}'


def exact(swift, c, field):
    if swift != c:
        raise Mismatch(f'{field}: Swift {swift!r}, C {c!r}')


def close(swift, c, tolerance, field):
    difference = abs(float(swift) - float(c))
    if not math.isfinite(difference) or difference > tolerance:
        raise Mismatch(f'{field}: Swift {swift}, C {c}, difference {difference}')
    return difference


def close_all(swift, c, tolerance, field):
    exact(len(swift), len(c), field + ' length')
    return max(close(a, b, tolerance, field) for a, b in zip(swift, c))


def compare_trace(captures, swift):
    records = messages = 0
    with (swift / 'opcodes.txt').open() as port:
        pairs = itertools.zip_longest(normalized_c_trace(captures / 'opcodes.txt'), port)
        for line, (c, ours) in enumerate(pairs, 1):
            exact(ours.rstrip() if ours else None, c, f'opcode trace line {line}')
            if c.startswith('P '):
                records += 1
            else:
                messages += 1
    return records, messages


def compare_checkpoint(captures, swift, frame, camera_row, rng_state):
    s = json.loads((swift / f'frame-{frame:06d}.json').read_text())
    field = f'frame {frame}'
    exact((s['number'], s['map'], s['signOn']), (frame, camera_row['map'], int(camera_row['signon'])), field)
    close(s['time'], camera_row['client_time'], 1e-9, field + ' time')
    close(s['camera']['fieldOfViewX'], camera_row['fov_x'], 1e-4, field + ' fov')
    errors = (close_all(s['camera']['origin'], [camera_row[k] for k in 'xyz'], UNIT, field + ' camera origin'),
              close_all(s['camera']['angles'], [camera_row[k] for k in ('pitch', 'yaw', 'roll')], DEGREE,
                        field + ' camera angles'))
    with (captures / f'demo-{frame:03d}.entities.tsv').open() as rows:
        entities = list(csv.DictReader(rows, delimiter='\t'))
    exact([pose['id'] for pose in s['entities']], [int(e['id']) for e in entities], field + ' entity numbers')
    models = {}
    for pose, entity in zip(s['entities'], entities):
        models[pose['id']] = pose['model']
        exact((s['modelNames'][pose['model']], pose['frame'], pose['skin']),
              (entity['model'], int(entity['frame']), int(entity['skin'])), f'{field} entity {pose["id"]}')
        close_all(pose['origin'], [entity['origin_' + k] for k in 'xyz'], UNIT, f'{field} entity {pose["id"]}')
        close_all(pose['angles'], [entity[k] for k in ('pitch', 'yaw', 'roll')], DEGREE, f'{field} entity {pose["id"]}')
    for row in (captures / f'client-{frame:03d}.tsv').read_text().splitlines():
        kind, *values = row.split('\t')
        if kind == 'fraction':
            close(s['fraction'], values[0], 1e-6, field + ' interpolation fraction')
        elif kind == 'state':
            exact((s['viewEntity'], s['items']), (int(values[4]), int(values[5]) & 0xffffffff), field + ' view entity')
            close(s['previousServerTime'], values[2], 1e-9, field + ' previous server time')
            close(s['serverTime'], values[3], 1e-9, field + ' server time')
        elif kind == 'style':
            exact(s['lightStyles'][int(values[0])], values[1] if len(values) > 1 else '', field + ' light style')
        elif kind == 'stat':
            exact(s['stats'][int(values[0])], int(values[1]), field + f' stat {values[0]}')
        elif kind == 'model':
            exact(models[int(values[0])], int(values[1]), field + ' model index')
        elif kind == 'weapon':
            weapon = s.get('weapon')
            if weapon is None:
                exact(values[0], '', field + ' weapon')
            else:
                exact((s['modelNames'][weapon['model']], weapon['frame']), (values[0], int(values[1])), field + ' weapon')
                close_all(weapon['origin'], values[2:5], UNIT, field + ' weapon origin')
                close_all(weapon['angles'], values[5:8], DEGREE, field + ' weapon angles')
        else:
            raise Mismatch(f'{field}: unexpected reference row {kind}')
    exact(bytes(s['palette']), (captures / f'demo-{frame:03d}.pal').read_bytes(), field + ' palette')
    exact(s['randomState'], rng_state, field + ' random generator')
    particles = (captures / f'particles-{frame:03d}.tsv').read_text().splitlines()
    exact(len(s['particles']), len(particles), field + ' particle count')
    for index, (particle, row) in enumerate(zip(s['particles'], particles)):
        color, *position = row.split('\t')
        exact(particle['color'], int(color), f'{field} particle {index} colour')
        close_all(particle['origin'], position, UNIT, f'{field} particle {index} origin')
    return errors


def run_case(binary, tool, data, workspace, command, flags, demo):
    run = Path(tempfile.mkdtemp(dir=workspace))
    stage_run_directory(data, run)
    env = {**os.environ, 'QUAKE_REFERENCE_MODE': 'replay'}
    result = subprocess.run(['quake-reference', '+con_notifytime', '0', '+' + command, demo], executable=binary,
                            cwd=run, env=env, capture_output=True, timeout=180)
    if result.returncode or b'Error' in result.stdout + result.stderr:
        raise Mismatch((result.stdout + result.stderr).decode(errors='replace')[-2000:])
    swift = run / 'swift'
    subprocess.run([tool, 'replay', '--data', run / 'id1', '--demo', demo, '--frames',
                    ','.join(map(str, CHECKPOINTS)), '--out', swift, *flags], check=True, stdout=subprocess.DEVNULL)
    captures = run / 'captures'
    records, messages = compare_trace(captures, swift)
    with (captures / 'demo.views.tsv').open() as rows:
        cameras = list(csv.DictReader(rows, delimiter='\t'))
    exact([int(row['frame']) for row in cameras], list(CHECKPOINTS), 'checkpoint frames')
    with (captures / 'demo.clock.tsv').open() as rows:
        rng = {int(r['call']): int(r['rng_state']) for r in csv.DictReader(rows, delimiter='\t')}
    worst = [0.0, 0.0]
    for row in cameras:
        frame = int(row['frame'])
        position, angle = compare_checkpoint(captures, swift, frame, row, rng[frame])
        worst = [max(worst[0], position), max(worst[1], angle)]
    return records, messages, worst


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--data', type=Path, default=default_data_directory(),
                        help='retail id1 directory (default: $SWIFTQUAKE_DATA or Game Files/id1)')
    arguments = parser.parse_args()
    binary = build(HERE / 'build')
    tool = build_quaketool()
    failures, checkpoints = [], 0
    with tempfile.TemporaryDirectory(dir=HERE / 'build') as workspace:
        for command, flags in MODES:
            boundaries = 0
            for demo in DEMOS:
                name = f'{command} {demo}'
                try:
                    records, messages, worst = run_case(binary, tool, arguments.data.resolve(), workspace,
                                                        command, flags, demo)
                except Mismatch as mismatch:
                    failures.append(name)
                    print(f'DIFFERS\t{name}\t{mismatch}')
                    continue
                boundaries += messages
                checkpoints += len(CHECKPOINTS)
                print(f'match\t{name}\t{records} records, {messages} opcode boundaries; largest camera error '
                      f'{worst[0]:.6f} units, {worst[1]:.6f} degrees')
            print(f'{command}: {boundaries} opcode boundaries matched')
    if failures:
        sys.exit(f'{len(failures)} replay(s) differ: {", ".join(failures)}')
    print(f'All {len(DEMOS) * len(MODES)} replays and {checkpoints} checkpoints match the C reference.')


if __name__ == '__main__':
    main()
