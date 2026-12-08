#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Compare the software renderer with the C reference's (the Phase 5 gate, T5.6).

Each retail demo is played in both engines at 60 host frames a second. At frames 32, 128 and 256 the C
reference saves the 3D view after each raster stage (world, models, weapon, particles, screen) and the
finished 320x200 screen with the status bar and console; `quaketool render` saves the same images. Every
palette index must match: 9 screens and 45 stages, 0 differing indices.

The depth buffer after the particle stage is compared too and its differences are reported, but they do
not fail the gate: no pixel depends on them once the frame is finished.
"""
import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from build import HERE, build
from reproduce import default_data_directory, stage_run_directory
from verify_spawn import build_quaketool

DEMOS = ('demo1', 'demo2', 'demo3')
CHECKPOINTS = (32, 128, 256)
STAGES = ('world', 'models', 'weapon', 'particles', 'screen')
WIDTH = 320


class Mismatch(Exception):
    pass


def differences(c, swift):
    if len(c) != len(swift):
        raise Mismatch(f'size: Swift {len(swift)} bytes, C {len(c)} bytes')
    return [index for index, (a, b) in enumerate(zip(c, swift)) if a != b]


def describe(name, indices):
    xs = [index % WIDTH for index in indices]
    ys = [index // WIDTH for index in indices]
    return f'{name}: {len(indices)} indices differ, first at ({xs[0]}, {ys[0]}), box x {min(xs)}-{max(xs)} ' \
           f'y {min(ys)}-{max(ys)}'


def compare_images(captures, swift):
    """Returns the image count and the number of depth values that differ."""
    names = [f'frame-{frame:06d}.{stage}.idx' for frame in CHECKPOINTS for stage in STAGES]
    names += [f'demo-{frame:03d}.idx' for frame in CHECKPOINTS]
    for name in names:
        indices = differences((captures / name).read_bytes(), (swift / name).read_bytes())
        if indices:
            raise Mismatch(describe(name, indices))
    for frame in CHECKPOINTS:
        palette = f'demo-{frame:03d}.pal'
        if (captures / palette).read_bytes() != (swift / palette).read_bytes():
            raise Mismatch(f'{palette} differs')
    depth = 0
    for frame in CHECKPOINTS:
        name = f'frame-{frame:06d}.z16'
        c, ours = (captures / name).read_bytes(), (swift / name).read_bytes()
        depth += sum(1 for index in range(0, len(c), 2) if c[index:index + 2] != ours[index:index + 2])
    return len(names), depth


def run_case(binary, tool, data, workspace, demo):
    run = Path(tempfile.mkdtemp(dir=workspace))
    stage_run_directory(data, run)
    env = {**os.environ, 'QUAKE_REFERENCE_MODE': 'software'}
    result = subprocess.run(['quake-reference', '+con_notifytime', '0', '+playdemo', demo], executable=binary,
                            cwd=run, env=env, capture_output=True, timeout=180)
    if result.returncode or b'Error' in result.stdout + result.stderr:
        raise Mismatch((result.stdout + result.stderr).decode(errors='replace')[-2000:])
    swift = run / 'swift'
    subprocess.run([tool, 'render', '--data', run / 'id1', '--demo', demo, '--frames',
                    ','.join(map(str, CHECKPOINTS)), '--out', swift], check=True, stdout=subprocess.DEVNULL)
    return compare_images(run / 'captures', swift)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--data', type=Path, default=default_data_directory(),
                        help='retail id1 directory (default: $SWIFTQUAKE_DATA or Game Files/id1)')
    arguments = parser.parse_args()
    binary = build(HERE / 'build')
    tool = build_quaketool()
    failures, images = [], 0
    with tempfile.TemporaryDirectory(dir=HERE / 'build') as workspace:
        for demo in DEMOS:
            try:
                count, depth = run_case(binary, tool, arguments.data.resolve(), workspace, demo)
            except Mismatch as mismatch:
                failures.append(demo)
                print(f'DIFFERS\t{demo}\t{mismatch}')
                continue
            images += count
            print(f'match\t{demo}\t{count} images, 0 differing indices; {depth} depth values differ')
    if failures:
        sys.exit(f'{len(failures)} demo(s) differ: {", ".join(failures)}')
    print(f'All {images} software-rendered images match the C reference index for index.')


if __name__ == '__main__':
    main()
