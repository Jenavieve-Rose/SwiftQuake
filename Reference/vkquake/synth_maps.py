# SPDX-License-Identifier: GPL-2.0-or-later
"""Writes generated levels and texture WADs for verify_assets.py's bsp step (2.0 chunk 12.5, T12.5).

No installed map keeps a texture in an external WAD, so these copies of the room fixture
(Engine/Tests/QuakeAssetsTests/Fixtures/room.bsp, textures floor, roof, wall and step) do: their textures have a
first mip offset of 0 and their worldspawn names WADs by every route `W_LoadWadList` takes. Between them they cover a
WAD2 and a WAD3 texture, a WAD3 palette, a lump of the wrong type, a texture of zero size, a texture no WAD holds,
the search order of several WADs and a stored mip offset that is not 40.
"""
from pathlib import Path
import struct

ROOM = Path(__file__).resolve().parents[2] / 'Engine/Tests/QuakeAssetsTests/Fixtures/room.bsp'
SIZE = 16
TEXELS = SIZE * SIZE // 64 * 85


def lumps(data):
    return [data[offset:offset + length] for offset, length in (struct.unpack_from('<ii', data, 4 + 8 * i)
                                                                for i in range(15))]


def build(parts):
    """A BSP29 file from fifteen lumps, each placed on a 4-byte boundary."""
    out = bytearray(struct.pack('<i', 29) + bytes(8 * 15))
    for index, part in enumerate(parts):
        out += bytes(-len(out) % 4)
        struct.pack_into('<ii', out, 4 + 8 * index, len(out), len(part))
        out += part
    return bytes(out)


def textures(parts, first_offsets):
    """The room's texture lump with each texture's mip offsets replaced; its pixels stay after the header."""
    lump = parts[2]
    count = struct.unpack_from('<i', lump)[0]
    records = []
    for index in range(count):
        offset = struct.unpack_from('<i', lump, 4 + 4 * index)[0]
        if offset == -1:  # the room's first entry is a missing texture
            records.append(None)
            continue
        name, width, height = struct.unpack_from('<16sII', lump, offset)
        first = first_offsets.get(name.rstrip(b'\0').decode(), 40)
        offsets = (first, 40 + SIZE * SIZE, 40 + SIZE * SIZE * 5 // 4, 40 + SIZE * SIZE * 21 // 16)
        records.append(struct.pack('<16sII4I', name, width, height, *offsets) + lump[offset + 40:offset + 40 + TEXELS])
    out = bytearray(struct.pack('<i', count))
    position = 4 + 4 * count
    for record in records:
        out += struct.pack('<i', -1 if record is None else position)
        position += 0 if record is None else len(record)
    return bytes(out) + b''.join(record for record in records if record)


def miptex(name, seed, *, width=SIZE, height=SIZE, palette=None, early_count=None):
    """A mip texture lump: a header, mip data and, for WAD3, a colour count and colours."""
    body = bytearray((i * 13 + seed) & 255 for i in range(width * height // 64 * 85))
    if early_count is not None:
        body[-40:] = bytes([early_count]) * 40  # vkQuake sizes its buffer from these bytes (`filepos + pixels`)
    header = struct.pack('<16sII4I', name.encode(), width, height, 40, 40 + width * height,
                         40 + width * height * 5 // 4, 40 + width * height * 21 // 16)
    tail = b'' if palette is None else struct.pack('<H', len(palette) // 3) + palette + b'\0\0'
    return header + bytes(body) + tail


def wad(kind, entries):
    """A WAD2 or WAD3 file of (name, type, data) lumps."""
    out = bytearray(kind + bytes(8))
    directory = bytearray()
    for name, lump_type, data in entries:
        directory += struct.pack('<iiiBBH16s', len(out), len(data), len(data), lump_type, 0, 0, name.encode())
        out += data
    struct.pack_into('<ii', out, 4, len(entries), len(out))
    return bytes(out + directory)


def level(parts, entities, first_offsets):
    new = list(parts)
    new[0] = entities.encode() + b'\0'
    new[2] = textures(parts, first_offsets)
    return build(new)


def write(folder: Path):
    parts = lumps(ROOM.read_bytes())
    external = {'floor': 0, 'roof': 0, 'wall': 0, 'step': 0}
    palette = bytes((i * 3 + c * 70) & 255 for i in range(256) for c in range(3))
    files = {
        # Searched third, second, first: floor comes from second.wad, roof from gfx/third.wad with its palette,
        # wall's lump is a picture so the BSP's bytes are used, and no WAD holds step.
        'maps/wadroom.bsp': level(parts, '{\n"classname" "worldspawn"\n"wad" "C:/dev/wads/first.wad;second;'
                                         'gfx\\third.wad"\n}\n', external),
        'first.wad': wad(b'WAD2', [('floor', 68, miptex('floor', 1)), ('roof', 68, miptex('roof', 2))]),
        'second.wad': wad(b'WAD2', [('FLOOR', 68, miptex('floor', 3))]),
        'gfx/third.wad': wad(b'WAD3', [('roof', 67, miptex('roof', 4, palette=palette, early_count=255)),
                                       ('wall', 66, miptex('wall', 5))]),
        # A `_wad` key; an empty entry is read as `?model?.wad` and the list goes on, so never.wad is searched
        # first and supplies floor. hl.wad holds roof with no size, wall cut short so vkQuake's read runs on into
        # step's lump (but not so short that mip 0 passes the end of vkQuake's buffer, which would read undefined
        # memory), and step with a short palette.
        'maps/hlroom.bsp': level(parts, '{\n"classname" "worldspawn"\n"_wad " "hl;;never"\n}\n', external),
        'hl.wad': wad(b'WAD3', [('floor', 68, miptex('floor', 6)), ('roof', 67, miptex('roof', 7, width=0)),
                                ('wall', 68, miptex('wall', 8)[:340]),
                                ('step', 67, miptex('step', 9, palette=palette[:12], early_count=255))]),
        'never.wad': wad(b'WAD2', [('floor', 68, miptex('floor', 10))]),
        # No WAD key: every external texture falls back; roof stores a first offset that is not 40.
        'maps/nowad.bsp': level(parts, '{\n"classname" "worldspawn"\n}\n', {'floor': 0, 'roof': 100}),
    }
    for name, data in files.items():
        path = folder / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
