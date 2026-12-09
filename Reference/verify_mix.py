#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Compare the sound mix of the C reference and `quaketool mix` (the Phase 8 test T8.1).

Both engines load e1m1 for its ambient sound levels and play the scripted scene in
QuakeClientTests/Fixtures/e1m1-mix.tsv for 512 host frames at 60 a second: static and entity sounds,
stops, local sounds and a moving listener. The C mix comes from WinQuake's own snd_dma.c and snd_mix.c
painting into the capture DMA buffer (snd_capture.c). It must match the pinned SHA-256 digest, and the
Swift mix must be the same bytes. Only the digest is pinned: the mix is made of retail sounds.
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

FIXTURES = ENGINE_TESTS / 'QuakeClientTests/Fixtures'
SCRIPT = FIXTURES / 'e1m1-mix.tsv'
DIGEST = FIXTURES / 'e1m1-mix.sha256'


def reference_mix(binary, run):
    shutil.copy(SCRIPT, run / SCRIPT.name)
    with (run / 'mix.log').open('wb') as log:
        subprocess.run(['quake-reference'], executable=binary, cwd=run,
                       env={**os.environ, 'QUAKE_REFERENCE_MODE': 'mix'},
                       stdout=log, stderr=subprocess.STDOUT, check=True, timeout=120)
    return (run / 'captures/mix.raw').read_bytes()


def swift_mix(tool, data, run):
    output = run / 'swift-mix.raw'
    subprocess.run([tool, 'mix', '--data', data, '--script', SCRIPT, '--output', output], check=True)
    return output.read_bytes()


def first_difference(ours, theirs):
    for index, (mine, reference) in enumerate(zip(ours, theirs)):
        if mine != reference:
            frame = index // 4
            return f'first difference at byte {index} (sample frame {frame}, host frame {frame * 60 // 11025})'
    return f'lengths differ: Swift {len(ours)} bytes, C {len(theirs)}'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--data', type=Path, default=default_data_directory())
    parser.add_argument('--keep', action='store_true', help='keep the run directory')
    arguments = parser.parse_args()
    binary = build(HERE / 'build')
    tool = build_quaketool()
    run = Path(tempfile.mkdtemp(prefix='swiftquake-mix-'))
    try:
        stage_run_directory(arguments.data, run)
        reference = reference_mix(binary, run)
        digest = hashlib.sha256(reference).hexdigest()
        pinned = DIGEST.read_text().split()[0]
        if digest != pinned:
            raise SystemExit(f'The C mix ({digest}) no longer matches the pinned digest {pinned}')
        ours = swift_mix(tool, arguments.data, run)
        if ours != reference:
            raise SystemExit(f'T8.1: the Swift mix differs from C: {first_difference(ours, reference)}')
        print(f'T8.1: {len(reference) // 4} stereo sample frames over 512 host frames match byte for byte')
    finally:
        if arguments.keep:
            print(f'Run directory: {run}')
        else:
            shutil.rmtree(run, ignore_errors=True)


if __name__ == '__main__':
    sys.exit(main())
