#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Build the vkQuake reference (2.0 chunk 11.4): the extended profile's oracle.

The pinned commit is fetched once from GitHub as a tarball and checked against its SHA-256, never taken from a
working tree. `patches/` adds determinism (the injected clock, the harness's seeded generator, one task worker, one
server tick per host frame, scalar maths) and the capture hooks; `capture_vk.c` replaces `main_sdl.c`. Meson builds
it with -ffp-contract=off against Homebrew SDL3 and MoltenVK. Nothing here ships, and nothing is committed except
this folder's own files (design doc 2.0, A11.2).

Three variants are built:

- `reference`: the pinned commit with `patches/` only, used to find divergences (`calibrate.py --raw`).
- `extended`: `reference` plus the revert patches of the entries the owner ruled do not affect a mod running
  (`KEPT_WINQUAKE`, decision D-28). The extended profile keeps WinQuake's behaviour for those, so this is its oracle.
- `calibrated`: `reference` plus every patch in `ledger/`, so the result must equal WinQuake byte for byte (T11.3).
"""
import hashlib
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import urllib.request

HERE = Path(__file__).resolve().parent
BUILD = HERE.parent / 'build/vkquake'
COMMIT = '749b4fd43fe8b8554b34163dc9469c4a08a4def1'  # tag 1.37.0
TARBALL_URL = f'https://github.com/Novum/vkQuake/archive/{COMMIT}.tar.gz'
TARBALL_SHA256 = 'ae937ca7e9b49483ab3a3586346a91db408effe48a6c5f49f9df16af7549576c'
# Ledger entries whose WinQuake side the extended profile keeps (owner ruling D-28; `Divergence.affectsModsRunning`).
KEPT_WINQUAKE = ('L01', 'L07', 'L08', 'L12', 'L15', 'L17', 'L18', 'L19')
VARIANTS = ('reference', 'extended', 'calibrated')
MESON_OPTIONS = ['-Dbuildtype=release', '-Dwerror=false', '-Duse_codec_mp3=disabled', '-Duse_codec_flac=disabled',
                 '-Duse_codec_vorbis=disabled', '-Duse_codec_opus=disabled', '-Duse_sdl3=enabled']


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def tarball():
    """The pinned source, downloaded once into Reference/build/vkquake and checked every time."""
    path = BUILD / f'vkQuake-{COMMIT[:7]}.tar.gz'
    if not path.exists():
        BUILD.mkdir(parents=True, exist_ok=True)
        with urllib.request.urlopen(TARBALL_URL) as response, tempfile.NamedTemporaryFile(dir=BUILD, delete=False) as out:
            shutil.copyfileobj(response, out)
        Path(out.name).replace(path)
    if sha256(path) != TARBALL_SHA256:
        raise SystemExit(f'{path} does not match the pinned SHA-256; delete it to fetch again')
    return path


def ledger_patches(variant):
    """The revert patches a variant applies."""
    patches = sorted((HERE / 'ledger').glob('*.patch'))
    if variant == 'calibrated':
        return patches
    if variant == 'extended':
        return [patch for patch in patches if patch.name[:3] in KEPT_WINQUAKE]
    return []


def inputs(variant):
    return [Path(__file__), HERE / 'capture_vk.c', HERE / 'reference_vk.h',
            *sorted((HERE / 'patches').glob('*.patch')), *ledger_patches(variant)]


def build(variant='reference'):
    """Builds `vkquake-<variant>` unless an identical build exists; returns its path."""
    if variant not in VARIANTS:
        raise SystemExit(f'unknown variant {variant}; expected one of {", ".join(VARIANTS)}')
    name = f'vkquake-{variant}'
    binary = BUILD / name
    digest = hashlib.sha256(b''.join(sha256(f).encode() for f in inputs(variant)) + TARBALL_SHA256.encode()).hexdigest()
    stamp = BUILD / f'{name}.inputs'
    if binary.exists() and stamp.exists() and stamp.read_text() == digest:
        return binary
    source_archive = tarball()
    work = BUILD / f'{name}-work'
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    subprocess.run(['tar', '-xzf', source_archive, '-C', work], check=True)
    source = work / f'vkQuake-{COMMIT}'
    patches = sorted((HERE / 'patches').glob('*.patch')) + ledger_patches(variant)
    for patch in patches:
        subprocess.run(['patch', '-s', '-p1', '-i', patch], cwd=source, check=True)
    shutil.copy(HERE / 'capture_vk.c', source / 'Quake/capture_vk.c')
    c_args = f"-Dc_args=-ffp-contract=off -include {HERE / 'reference_vk.h'}"
    subprocess.run(['meson', 'setup', work / 'out', *MESON_OPTIONS, c_args], cwd=source, check=True,
                   stdout=subprocess.DEVNULL)
    subprocess.run(['ninja', '-C', work / 'out'], check=True, stdout=subprocess.DEVNULL)
    # A new file, not an overwrite: macOS kills a binary rewritten in place under its cached code signature.
    binary.unlink(missing_ok=True)
    shutil.copy(work / 'out/vkquake', binary)
    stamp.write_text(digest)
    return binary


if __name__ == '__main__':
    print(build(sys.argv[1] if len(sys.argv) > 1 else 'reference'))
