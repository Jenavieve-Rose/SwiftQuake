# SPDX-License-Identifier: GPL-2.0-or-later
"""Writes a game folder of generated images for verify_assets.py's images step (2.0 chunk 12.5, T12.5).

The installed games hold only plain TGA, one PNG and LMP files, so this folder covers the rest of what
`Image_LoadImage` reads: every TGA kind stb_image accepts (true colour, grey and colour-mapped, raw and RLE, 15, 16,
24 and 32 bits, bottom-up and top-down, an ID field, an index past the palette, a short file), PCX with row padding,
PNG in every colour type and depth, JPEG made by `sips`, LMP with right and wrong sizes, and the lookup's order
(png before tga before jpg in one folder, a higher folder before a better extension).
"""
from pathlib import Path
import struct
import subprocess
import zlib

WIDTH, HEIGHT = 7, 5  # odd sizes catch row padding and flips


def pattern(components, seed=0):
    """Distinct bytes per pixel and component, so a swapped channel or row shows in the hash."""
    return bytes((x * 37 + y * 91 + c * 53 + seed) & 255
                 for y in range(HEIGHT) for x in range(WIDTH) for c in range(components))


def tga(image_type, bits, data, *, descriptor=0, colormap=None, colormap_bits=0, ident=b'', width=WIDTH,
        height=HEIGHT, first_entry=0):
    """A TGA header, optional ID field and palette, then `data` as given."""
    entries = 0 if colormap is None else len(colormap) // max(colormap_bits // 8, 2)
    header = struct.pack('<BBBHHBHHHHBB', len(ident), 1 if colormap is not None else 0, image_type, first_entry,
                         entries, colormap_bits, 0, 0, width, height, bits, descriptor)
    return header + ident + (colormap or b'') + data


def rle(pixels, size):
    """TGA RLE: alternating raw and repeated packets."""
    out = bytearray()
    units = [pixels[i:i + size] for i in range(0, len(pixels), size)]
    index = 0
    while index < len(units):
        run = 1
        while index + run < len(units) and units[index + run] == units[index] and run < 128:
            run += 1
        if run > 1:
            out += bytes([0x80 | (run - 1)]) + units[index]
        else:
            raw = 1
            while index + raw < len(units) and raw < 128 and units[index + raw] != units[index + raw - 1]:
                raw += 1
            out += bytes([raw - 1]) + b''.join(units[index:index + raw])
            run = raw
        index += run
    return bytes(out)


def repeated(components):
    """A pattern with runs, so RLE packets repeat."""
    return b''.join(bytes([(i // 3) * 40 & 255] * components) for i in range(WIDTH * HEIGHT))


def png(color_type, depth, rows, palette=None, transparency=None):
    def chunk(kind, body):
        return struct.pack('>I', len(body)) + kind + body + struct.pack('>I', zlib.crc32(kind + body))
    raw = b''.join(b'\0' + row for row in rows)
    out = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', WIDTH, HEIGHT, depth, color_type, 0, 0, 0))
    if palette:
        out += chunk(b'PLTE', palette)
    if transparency:
        out += chunk(b'tRNS', transparency)
    return out + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b'')


def png_rows(components, depth):
    if depth == 16:
        data = pattern(components * 2, 7)
        return [data[y * WIDTH * components * 2:(y + 1) * WIDTH * components * 2] for y in range(HEIGHT)]
    if depth < 8:
        per_byte = 8 // depth
        rows = []
        for y in range(HEIGHT):
            values = [(x * 3 + y) % (1 << depth) for x in range(WIDTH)]
            values += [0] * (-len(values) % per_byte)
            rows.append(bytes(sum(v << (8 - depth * (k + 1)) for k, v in enumerate(values[i:i + per_byte]))
                              for i in range(0, len(values), per_byte)))
        return rows
    data = pattern(components)
    return [data[y * WIDTH * components:(y + 1) * WIDTH * components] for y in range(HEIGHT)]


def pcx(width, height, pixels, bytes_per_line):
    header = struct.pack('<BBBBHHHHHH', 0x0a, 5, 1, 8, 0, 0, width - 1, height - 1, 72, 72)
    header += bytes(48) + bytes([0, 1]) + struct.pack('<HH', bytes_per_line, 1) + bytes(58)
    body = bytearray()
    for y in range(height):
        row = pixels[y * width:(y + 1) * width] + bytes([0xee] * (bytes_per_line - width))
        x = 0
        while x < len(row):
            run = 1
            while x + run < len(row) and row[x + run] == row[x] and run < 63:
                run += 1
            if run > 1 or row[x] >= 0xc0:
                body += bytes([0xc0 | run, row[x]])
            else:
                body.append(row[x])
            x += run
    palette = bytes((i * 7 + c * 29) & 255 for i in range(256) for c in range(3))
    return header + bytes(body) + b'\x0c' + palette


def write(folder: Path):
    files = {}
    rgb, rgba, grey = pattern(3), pattern(4), pattern(1)
    files['textures/tga_rgb24'] = tga(2, 24, rgb)
    files['textures/tga_rgba32_topdown'] = tga(2, 32, rgba, descriptor=0x28)
    files['textures/tga_ident'] = tga(2, 24, rgb, ident=b'made by synth_images')
    files['textures/tga_grey'] = tga(3, 8, grey)
    files['textures/tga_grey_alpha'] = tga(3, 16, pattern(2))
    files['textures/tga_rgb16'] = tga(2, 16, pattern(2, 3))
    files['textures/tga_rgb15'] = tga(2, 15, pattern(2, 5))
    files['textures/tga_rle32'] = tga(10, 32, rle(repeated(4), 4))
    files['textures/tga_rle24_topdown'] = tga(10, 24, rle(repeated(3), 3), descriptor=0x20)
    files['textures/tga_rle_grey'] = tga(11, 8, rle(repeated(1), 1))
    palette24 = bytes((i * 11 + c * 77) & 255 for i in range(16) for c in range(3))
    indices = bytes((x + y * 3) % 18 for y in range(HEIGHT) for x in range(WIDTH))  # 16 and 17 are past the end
    files['textures/tga_mapped24'] = tga(1, 8, indices, colormap=palette24, colormap_bits=24)
    files['textures/tga_mapped32'] = tga(1, 8, indices, colormap=pattern(4)[:64], colormap_bits=32)
    files['textures/tga_mapped16'] = tga(1, 8, indices, colormap=pattern(2)[:32], colormap_bits=16)
    files['textures/tga_mapped_index16'] = tga(1, 16, b''.join(struct.pack('<H', i) for i in indices),
                                               colormap=palette24, colormap_bits=24)
    files['textures/tga_mapped_rle'] = tga(9, 8, rle(bytes(i % 16 // 4 for i in range(WIDTH * HEIGHT)), 1),
                                           colormap=palette24, colormap_bits=24)
    files['textures/tga_first_entry'] = tga(1, 8, indices, colormap=palette24, colormap_bits=24, first_entry=2)
    files['textures/tga_short'] = tga(2, 24, rgb[:40])
    files['textures/tga_bad_type'] = tga(4, 24, rgb)
    files = {name + '.tga': data for name, data in files.items()}

    files['textures/pcx_odd.pcx'] = pcx(WIDTH, HEIGHT, bytes((x * 50 + y) & 255 for y in range(HEIGHT)
                                                             for x in range(WIDTH)), WIDTH + 1)
    files['textures/pcx_runs.pcx'] = pcx(WIDTH, HEIGHT, bytes(200 + (x // 3) for y in range(HEIGHT)
                                                              for x in range(WIDTH)), WIDTH + 1)

    files['textures/png_rgb8.png'] = png(2, 8, png_rows(3, 8))
    files['textures/png_rgba8.png'] = png(6, 8, png_rows(4, 8))
    files['textures/png_grey8.png'] = png(0, 8, png_rows(1, 8))
    files['textures/png_grey_alpha8.png'] = png(4, 8, png_rows(2, 8))
    files['textures/png_rgb16.png'] = png(2, 16, png_rows(3, 16))
    files['textures/png_rgba16.png'] = png(6, 16, png_rows(4, 16))
    files['textures/png_grey16.png'] = png(0, 16, png_rows(1, 16))
    for depth in (1, 2, 4):
        files[f'textures/png_grey{depth}.png'] = png(0, depth, png_rows(1, depth))
    files['textures/png_palette8.png'] = png(3, 8, [bytes((x + y) % 16 for x in range(WIDTH)) for y in range(HEIGHT)],
                                             palette=palette24)
    files['textures/png_palette_trns.png'] = png(3, 4, png_rows(1, 4), palette=palette24,
                                                 transparency=bytes(range(0, 256, 32)))
    files['textures/png_grey_trns.png'] = png(0, 8, png_rows(1, 8), transparency=struct.pack('>H', grey[0]))

    files['gfx/lmp_good.lmp'] = struct.pack('<ii', WIDTH, HEIGHT) + grey
    files['gfx/lmp_long.lmp'] = struct.pack('<ii', WIDTH, HEIGHT) + grey + b'\0'

    # Lookup order: png beats tga beats jpg in one folder; this folder beats id1's gfx/pause.lmp.
    files['textures/order.tga'] = files['textures/tga_rgb24.tga']
    files['textures/order.png'] = files['textures/png_rgb8.png']
    files['textures/order2.jpg'] = b'not a jpeg'
    files['textures/order2.tga'] = files['textures/tga_grey.tga']
    files['gfx/pause.tga'] = files['textures/tga_rgba32_topdown.tga']
    # A .tga that holds a PNG: stb_image decides by content.
    files['textures/disguised.tga'] = files['textures/png_rgba8.png']

    (folder / 'maps').mkdir(parents=True, exist_ok=True)
    for name, data in files.items():
        path = folder / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    for source, target, options in (('png_rgb8.png', 'jpg_rgb.jpg', []),
                                    ('png_grey8.png', 'jpg_grey.jpg', []),
                                    ('png_rgba8.png', 'jpg_low.jpg', ['-s', 'formatOptions', '20'])):
        subprocess.run(['sips', '-s', 'format', 'jpeg', *options, str(folder / 'textures' / source), '--out',
                        str(folder / 'textures' / target)], check=True, capture_output=True)
