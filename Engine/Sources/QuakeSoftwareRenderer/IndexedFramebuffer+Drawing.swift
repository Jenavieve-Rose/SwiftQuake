// SPDX-License-Identifier: GPL-2.0-or-later
// The 2D primitives follow id Software's WinQuake draw.c (Draw_Character, Draw_String, Draw_Pic,
// Draw_TransPic, Draw_TransPicTranslate, Draw_ConsoleBackground, Draw_TileClear, Draw_Fill, Draw_FadeScreen).
// Where C stops with Sys_Error on bad coordinates, these draw nothing.
import QuakeAssets

extension IndexedFramebuffer {
    /// Palette index 255, which masked pictures leave undrawn.
    public static let transparentIndex: UInt8 = 255

    /// Draw_Character: one glyph of the character sheet; its index 0 pixels are transparent.
    public mutating func drawCharacter(_ character: UInt8, x: Int, y: Int, sheet: [UInt8]) {
        guard y > -8, y <= height - 8, x >= 0, x <= width - 8 else { return }
        let glyph = Int(character)
        var source = (glyph >> 4) * 1024 + (glyph & 15) * 8
        var top = y
        var rows = 8
        if y < 0 {
            rows = 8 + y
            source -= PictureLibrary.characterSheetSize * y
            top = 0
        }
        for row in 0..<rows {
            let line = source + row * PictureLibrary.characterSheetSize
            let target = (top + row) * width + x
            for column in 0..<8 where sheet[line + column] != 0 {
                pixels[target + column] = sheet[line + column]
            }
        }
    }

    /// Draw_String: characters left to right, 8 pixels apart.
    public mutating func drawString(_ text: some Sequence<UInt8>, x: Int, y: Int, sheet: [UInt8]) {
        var column = x
        for character in text {
            drawCharacter(character, x: column, y: y, sheet: sheet)
            column += 8
        }
    }

    /// Draw_Pic: an opaque picture.
    public mutating func drawPicture(_ picture: IndexedImage, x: Int, y: Int) {
        guard contains(picture, x: x, y: y) else { return }
        for row in 0..<picture.height {
            let source = row * picture.width
            let target = (y + row) * width + x
            pixels.replaceSubrange(
                target..<(target + picture.width), with: picture.pixels[source..<(source + picture.width)])
        }
    }

    /// Draw_TransPic: a picture whose index 255 pixels are left undrawn.
    public mutating func drawMaskedPicture(_ picture: IndexedImage, x: Int, y: Int) {
        guard contains(picture, x: x, y: y) else { return }
        for row in 0..<picture.height {
            for column in 0..<picture.width {
                let texel = picture.pixels[row * picture.width + column]
                if texel != Self.transparentIndex { pixels[(y + row) * width + x + column] = texel }
            }
        }
    }

    /// Draw_TransPicTranslate: a masked picture with each index passed through `translation`.
    public mutating func drawTranslatedPicture(_ picture: IndexedImage, x: Int, y: Int, translation: [UInt8]) {
        guard contains(picture, x: x, y: y) else { return }
        for row in 0..<picture.height {
            for column in 0..<picture.width {
                let texel = picture.pixels[row * picture.width + column]
                if texel != Self.transparentIndex { pixels[(y + row) * width + x + column] = translation[Int(texel)] }
            }
        }
    }

    /// Draw_Fill: a solid rectangle.
    public mutating func fill(x: Int, y: Int, width fillWidth: Int, height fillHeight: Int, color: UInt8) {
        let left = max(0, x)
        let right = min(width, x + fillWidth)
        guard left < right else { return }
        for row in max(0, y)..<min(height, y + fillHeight) {
            pixels.replaceSubrange(
                (row * width + left)..<(row * width + right), with: repeatElement(color, count: right - left))
        }
    }

    /// Draw_TileClear: a rectangle filled with a repeating tile aligned to the screen's origin.
    public mutating func tile(_ tile: IndexedImage, x: Int, y: Int, width tileWidth: Int, height tileHeight: Int) {
        guard tile.width > 0, tile.height > 0 else { return }
        for row in max(0, y)..<min(height, y + tileHeight) {
            let sourceRow = (row % tile.height) * tile.width
            for column in max(0, x)..<min(width, x + tileWidth) {
                pixels[row * width + column] = tile.pixels[sourceRow + column % tile.width]
            }
        }
    }

    /// Draw_FadeScreen: blacks out three pixels in four in a staggered pattern, behind a menu.
    public mutating func fadeScreen() {
        for row in 0..<height {
            let kept = (row & 1) << 1
            for column in 0..<width where column & 3 != kept {
                pixels[row * width + column] = 0
            }
        }
    }

    /// Draw_ConsoleBackground: the bottom `lines` rows of the console picture across the top of the screen.
    public mutating func drawConsoleBackground(_ background: IndexedImage, lines: Int) {
        let rows = min(lines, height)
        guard background.width > 0, rows > 0 else { return }
        let step = background.width * 0x10000 / width
        for row in 0..<rows {
            let source = (height - lines + row) * ViewProjection.screenHeight / height
            guard source >= 0, source < background.height else { continue }
            let start = source * background.width
            if background.width == width {
                pixels.replaceSubrange(
                    (row * width)..<((row + 1) * width), with: background.pixels[start..<(start + width)])
            } else {
                // A wider screen steps through the 320 columns in 16.16 fixed point.
                var fraction = 0
                for column in 0..<width {
                    pixels[row * width + column] = background.pixels[start + min(fraction >> 16, background.width - 1)]
                    fraction += step
                }
            }
        }
    }

    /// Draw_Pic clipped to the screen, for pictures a modern HUD lets hang over an edge.
    public mutating func drawClippedPicture(_ picture: IndexedImage, x: Int, y: Int, masked: Bool) {
        let left = max(0, -x)
        let right = min(picture.width, width - x)
        let top = max(0, -y)
        let bottom = min(picture.height, height - y)
        guard left < right, top < bottom else { return }
        for row in top..<bottom {
            for column in left..<right {
                let texel = picture.pixels[row * picture.width + column]
                if !masked || texel != Self.transparentIndex { pixels[(y + row) * width + x + column] = texel }
            }
        }
    }

    /// Draw_SubPic: part of a picture stretched into a rectangle, nearest texel.
    public mutating func drawStretchedPart(
        _ picture: IndexedImage, source: PixelRect, x: Int, y: Int, width drawWidth: Int, height drawHeight: Int
    ) {
        guard source.width > 0, source.height > 0, drawWidth > 0, drawHeight > 0 else { return }
        for row in 0..<drawHeight where y + row >= 0 && y + row < height {
            let sourceRow = min(source.y + row * source.height / drawHeight, picture.height - 1)
            for column in 0..<drawWidth where x + column >= 0 && x + column < width {
                let sourceColumn = min(source.x + column * source.width / drawWidth, picture.width - 1)
                pixels[(y + row) * width + x + column] = picture.pixels[sourceRow * picture.width + sourceColumn]
            }
        }
    }

    private func contains(_ picture: IndexedImage, x: Int, y: Int) -> Bool {
        x >= 0 && y >= 0 && x + picture.width <= width && y + picture.height <= height
    }
}
