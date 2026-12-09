#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Build the scalar WinQuake reference for arm64 from the workspace's Quake/WinQuake source.

The source is exported from the pinned Git revision of Quake/ (never from a working tree),
patched for arm64 and the capture hooks, and compiled with -ffp-contract=off so fused
multiply-add cannot hide floating-point differences (design doc R1).
"""
import concurrent.futures
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
QUAKE_REPOSITORY = HERE.parents[1] / 'Quake'
REVISION = 'bf4ac424ce754894ac8f1dae6a3981954bc9852d'
FLAGS = ['-arch', 'arm64', '-mmacosx-version-min=14.0', '-std=gnu89', '-O1', '-g',
         '-fcommon', '-fno-strict-aliasing', '-ffp-contract=off', '-fwrapv', '-w']
ENGINE_SOURCES = """chase cl_demo cl_input cl_main cl_parse cl_tent cmd common console crc cvar
d_edge d_fill d_init d_modech d_part d_polyse d_scan d_sky d_sprite d_surf d_vars d_zpoint
draw host host_cmd keys menu mathlib model net_loop net_main net_none net_vcr nonintel
pr_cmds pr_edict pr_exec r_aclip r_alias r_bsp r_draw r_edge r_efrag r_light r_main
r_misc r_part r_sky r_sprite r_surf r_vars sbar screen sv_main sv_move sv_phys sv_user
view wad world zone cd_null in_null snd_dma snd_mix snd_mem sys_null vid_null""".split()
HARNESS_SOURCES = ['capture.c', 'asset_probe.c', 'snd_capture.c']
# The network peer (T9.5) swaps the null driver for net_bsd.c's loopback, datagram and UDP drivers.
NETWORK_SOURCES = [name for name in ENGINE_SOURCES if name != 'net_none'] + ['net_bsd', 'net_dgrm', 'net_udp']


def export_source(work):
    """Exports Quake/WinQuake at the pinned revision and applies the reference patches."""
    archive = work / 'source.tar'
    subprocess.run(['git', '-C', QUAKE_REPOSITORY, 'archive', '-o', archive, REVISION, 'WinQuake'],
                   check=True)
    subprocess.run(['tar', '-xf', archive, '-C', work], check=True)
    source = work / 'WinQuake'
    for patch in sorted((HERE / 'patches').glob('*.patch')):
        subprocess.run(['patch', '-s', '-p1', '-i', patch], cwd=source, check=True)
    return source


def build(destination, network=False):
    """Builds `quake-reference`, or with `network` the UDP-capable `quake-netpeer`."""
    destination.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination) as work:
        work = Path(work)
        source = export_source(work)
        compiler = subprocess.check_output(['xcrun', '--find', 'clang'], text=True).strip()
        files = [source / (name + '.c') for name in (NETWORK_SOURCES if network else ENGINE_SOURCES)]
        files += [HERE / name for name in HARNESS_SOURCES]

        def compile_file(file):
            target = work / (file.stem + '.o')
            result = subprocess.run([compiler, *FLAGS, '-include', HERE / 'reference.h',
                                     '-I', source, '-c', file, '-o', target],
                                    capture_output=True, text=True)
            if result.returncode:
                raise RuntimeError(f'{file.name}: {result.stderr}')
            return target

        with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
            objects = list(pool.map(compile_file, files))
        binary = work / ('quake-netpeer' if network else 'quake-reference')
        subprocess.run([compiler, *FLAGS, *objects, '-o', binary], check=True)
        binary.replace(destination / binary.name)
    return destination / binary.name


if __name__ == '__main__':
    print(build(Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else HERE.parent / 'Reference/build'))
