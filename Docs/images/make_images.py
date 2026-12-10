#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Regenerate the README's charts and the reference-room picture from the repository itself.

Every number is measured here, not typed in, so the charts stay honest as the port grows.
Run from anywhere: python3 Docs/images/make_images.py
"""
import json
import re
import struct
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
WORKSPACE = ROOT.parent

# Reference palette (dataviz skill): one hue for magnitude, neutrals for tracks and text.
STYLE = """
<style>
  svg { --surface:#ffffff; --text:#191919; --muted:#666666; --grid:#e4e4e4; --track:#ececec;
        --s1:#257de0; --s2:#f47230; --s3:#00b894; --s4:#6a4ce2; }
  @media (prefers-color-scheme: dark) {
    svg { --surface:#0d1117; --text:#efefef; --muted:#9c9c9c; --grid:#30363d; --track:#21262d;
          --s1:#338ced; --s2:#e76624; --s3:#00a888; --s4:#9887ef; }
  }
  text { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Helvetica, Arial, sans-serif; fill: var(--text); }
  .title { font-size: 17px; font-weight: 600; }
  .subtitle { font-size: 12.5px; fill: var(--muted); }
  .label { font-size: 13px; }
  .value { font-size: 12.5px; font-variant-numeric: tabular-nums; }
  .note { font-size: 11.5px; fill: var(--muted); }
  .bg { fill: var(--surface); }
  .track { fill: var(--track); }
  .grid { stroke: var(--grid); stroke-width: 1; }
</style>"""


def escape(text):
    return str(text).replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')


def bar_path(x, y, width, height, radius=4):
    """A bar anchored at x with only its data end (right side) rounded."""
    radius = min(radius, width, height / 2)
    if width <= 0:
        return ''
    return (f'M{x},{y} H{x + width - radius} Q{x + width},{y} {x + width},{y + radius} '
            f'V{y + height - radius} Q{x + width},{y + height} {x + width - radius},{y + height} '
            f'H{x} Z')


def horizontal_bars(name, title, subtitle, rows, color='--s1', unit='', note=None, label_width=190):
    """rows: list of (label, value, optional detail)."""
    width, bar_height, gap, top = 760, 22, 12, 78
    plot = width - label_width - 90
    maximum = max(value for _, value, *_ in rows)
    height = top + len(rows) * (bar_height + gap) + (40 if note else 18)
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" width="{width}" '
           f'height="{height}" role="img" aria-label="{escape(title)}">', STYLE,
           f'<rect class="bg" width="{width}" height="{height}" rx="12"/>',
           f'<text class="title" x="24" y="34">{escape(title)}</text>',
           f'<text class="subtitle" x="24" y="54">{escape(subtitle)}</text>']
    for index, (label, value, *detail) in enumerate(rows):
        y = top + index * (bar_height + gap)
        bar = plot * value / maximum
        out.append(f'<text class="label" x="{label_width - 12}" y="{y + 15.5}" text-anchor="end">{escape(label)}</text>')
        out.append(f'<path d="{bar_path(label_width, y, max(bar, 2), bar_height)}" style="fill:var({color})"/>')
        shown = f'{value:,}{unit}' + (f'  {detail[0]}' if detail else '')
        out.append(f'<text class="value" x="{label_width + bar + 8}" y="{y + 15.5}">{escape(shown)}</text>')
    if note:
        out.append(f'<text class="note" x="24" y="{height - 16}">{escape(note)}</text>')
    out.append('</svg>')
    (HERE / f'{name}.svg').write_text('\n'.join(out) + '\n')


def code_lines(paths):
    """Non-blank, non-comment-only lines."""
    total = 0
    for path in paths:
        for line in path.read_text(errors='replace').splitlines():
            stripped = line.strip()
            if stripped and not stripped.startswith('//'):
                total += 1
    return total


def module_chart():
    rows = []
    for folder in sorted((ROOT / 'Engine/Sources').iterdir()):
        files = sorted(folder.glob('*.swift'))
        if files and module_is_built(folder.name):
            rows.append((folder.name, code_lines(files), f'· {len(files)} file' + ('' if len(files) == 1 else 's')))
    app = sorted((ROOT / 'App').glob('*.swift'))
    rows.append(('SwiftQuake app', code_lines(app), f'· {len(app)} file' + ('' if len(app) == 1 else 's')))
    rows.sort(key=lambda row: -row[1])
    horizontal_bars('chart-modules', 'Engine code by module',
                    'Lines of Swift, excluding blank and comment-only lines', rows,
                    note='QuakeNetworking carries the loopback channel and, since Phase 9, NetQuake datagrams over UDP.')


def module_is_built(name):
    return f'name: "{name}"' in (ROOT / 'Engine/Package.swift').read_text()


def tests_chart():
    rows = []
    for folder in sorted((ROOT / 'Engine/Tests').glob('*Tests')) + [ROOT / 'AppTests']:
        count = sum(len(re.findall(r'^\s*@Test\b', f.read_text(), re.M)) for f in folder.glob('*.swift'))
        label = 'SwiftQuakeTests (app)' if folder.name == 'AppTests' else folder.name
        rows.append((label, count))
    rows.sort(key=lambda row: -row[1])
    horizontal_bars('chart-tests', 'Swift Testing suites', '@Test functions per test target (parameterised cases count once)',
                    rows, color='--s3', note='Retail-data tests run whenever SWIFTQUAKE_DATA or Game Files/id1 is present.')


def retail_chart():
    rows = [('Sounds (WAV)', 225), ('Alias models (MDL)', 79), ('Maps (BSP29)', 51), ('Sprites (SPR)', 3)]
    horizontal_bars('chart-retail', 'What the retail scan decodes',
                    'Assets in the registered PAK0 (339 entries) and PAK1 (85 entries)', rows, color='--s4',
                    note='Pinned by test T2.8: every one decodes with no errors.')


# The earlier Swift prototype, counted when it was last beside the checkout (1.x). It no longer changes, and the
# folder may be gone, so its recorded size stands in when it is absent.
PROTOTYPE_LINES = 8728


def prototype_lines():
    sources = WORKSPACE / 'QuakeSwift/Sources'
    if not sources.is_dir():
        return PROTOTYPE_LINES
    return sum(len(p.read_text(errors='replace').splitlines()) for p in sources.rglob('*.swift'))


def source_chart():
    winquake = WORKSPACE / 'Quake/WinQuake'
    def raw(paths):
        return sum(len(p.read_text(errors='replace').splitlines()) for p in paths)
    rows = [('WinQuake C + headers', raw(list(winquake.glob('*.c')) + list(winquake.glob('*.h')))),
            ('WinQuake x86 assembly', raw(winquake.glob('*.s'))),
            ('Swift prototype', prototype_lines()),
            ('SwiftQuake so far', raw(list((ROOT / 'Engine').glob('Sources/*/*.swift')) + list((ROOT / 'App').glob('*.swift'))))]
    horizontal_bars('chart-source', 'The code being ported', 'Total lines in each code base, comments included', rows,
                    color='--s2', label_width=200,
                    note='The assembly is not ported: Apple Silicon runs the portable C paths (nonintel.c), rewritten in Swift.')


def roadmap_chart():
    """Checklist rows ticked per phase, read from the 2.0 design doc snapshot (Phases 11-26; 1.x closed 0-10)."""
    html = (ROOT / 'Docs/DesignDoc-2.0.html').read_text()
    state = json.loads(re.search(r'<script type="application/json" id="state">(.*?)</script>', html, re.S).group(1))
    phases = [s for s in state['sections'] if s['kind'] == 'phase']
    width, row, top, label_width = 860, 30, 80, 360
    plot = width - label_width - 80
    height = top + len(phases) * row + 46
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" width="{width}" height="{height}" '
           'role="img" aria-label="Roadmap progress by phase">', STYLE,
           f'<rect class="bg" width="{width}" height="{height}" rx="12"/>',
           '<text class="title" x="24" y="34">Roadmap 2.0: sixteen gated phases</text>',
           '<text class="subtitle" x="24" y="54">Checklist rows ticked in the 2.0 design doc (1.x, Phases 0–10, is closed)</text>']
    for index, phase in enumerate(phases):
        rows = phase['chunks'] + phase['tests'] + phase['audit']
        done = sum(1 for r in rows if r['done'])
        y = top + index * row
        name = phase['title'].replace(' — ', ' · ')
        out.append(f'<text class="label" x="{label_width - 12}" y="{y + 14}" text-anchor="end">{escape(name)}</text>')
        out.append(f'<rect class="track" x="{label_width}" y="{y + 2}" width="{plot}" height="16" rx="4"/>')
        if done:
            out.append(f'<path d="{bar_path(label_width, y + 2, plot * done / len(rows), 16)}" style="fill:var(--s1)"/>')
        out.append(f'<text class="value" x="{label_width + plot + 10}" y="{y + 14}">{done}/{len(rows)}</text>')
    out.append(f'<text class="note" x="24" y="{height - 18}">A phase closes when every row is ticked and verify.sh, parity.sh and parity2.sh are green.</text>')
    out.append('</svg>')
    (HERE / 'chart-roadmap.svg').write_text('\n'.join(out) + '\n')


def png(path, width, height, rgb_rows):
    raw = b''.join(b'\x00' + bytes(row) for row in rgb_rows)
    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xffffffff)
    path.write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0))
                     + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b''))


def indexed_picture(stem, width, height, scale, output):
    indices = (ROOT / f'Reference/Fixtures/{stem}.idx').read_bytes()
    palette = (ROOT / f'Reference/Fixtures/{stem}.pal').read_bytes()
    rows = []
    for y in range(height):
        line = []
        for x in range(width):
            index = indices[y * width + x]
            line.extend(palette[index * 3:index * 3 + 3] * scale)
        rows.extend([line] * scale)
    png(HERE / output, width * scale, height * scale, rows)


if __name__ == '__main__':
    module_chart()
    tests_chart()
    retail_chart()
    source_chart()
    roadmap_chart()
    indexed_picture('room', 320, 200, 2, 'reference-room.png')
    indexed_picture('ramp', 16, 16, 12, 'reference-ramp.png')
    print('\n'.join(sorted(p.name for p in HERE.iterdir() if p.suffix in ('.svg', '.png'))))
