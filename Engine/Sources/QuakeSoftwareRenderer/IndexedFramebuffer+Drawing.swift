// SPDX-License-Identifier: GPL-2.0-or-later
// The 2D primitives follow id Software's WinQuake draw.c (Draw_Character, Draw_String, Draw_Pic,
// Draw_TransPic, Draw_TransPicTranslate, Draw_ConsoleBackground, Draw_TileClear, Draw_Fill, Draw_FadeScreen).
// Where C stops with Sys_Error on bad coordinates, these draw nothing.
import QuakeAssets

extension IndexedFramebuffer {
    /// Palette index 255, which masked pictures leave undrawn.
    public static let transparentIndex: UInt8 = 255

    /// Draws one 8 by 8 glyph of the character sheet, as WinQuake's `Draw_Character` does.
    ///
    /// Pixels of palette index 0 are transparent. A glyph that is partly above the top of the canvas is
    /// clipped; one that would cross the left, right or bottom edge isn't drawn at all.
    ///
    /// ```swift
    /// screen.drawCharacter(UInt8(ascii: "A"), x: 8, y: 8, sheet: pictures.characters)
    /// ```
    ///
    /// - Parameters:
    ///   - character: The glyph's code, 0 to 255. The sheet has 16 glyphs across, so the high four bits
    ///     give the row and the low four the column.
    ///   - x: The glyph's left edge, in canvas pixels.
    ///   - y: The glyph's top edge, in canvas pixels. A value above -8 lets the glyph hang over the top.
    ///   - sheet: The character sheet's palette indices, `PictureLibrary.characterSheetSize` bytes per row.
    public mutating func drawCharacter(_ character: UInt8, x: Int, y: Int, sheet: [UInt8]) {
        guard y > -8, y <= canvasHeight - 8, x >= 0, x <= canvasWidth - 8 else { return }
        let glyph = Int(character)
        if overlayScale > 1 {
            let corner = (glyph >> 4) * 1024 + (glyph & 15) * 8
            for row in max(0, -y)..<8 {
                for column in 0..<8 {
                    let texel = sheet[corner + row * PictureLibrary.characterSheetSize + column]
                    if texel != 0 { plot(x + column, y + row, texel) }
                }
            }
            return
        }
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

    /// Draws characters left to right, 8 pixels apart, as WinQuake's `Draw_String` does.
    ///
    /// Each character goes through ``drawCharacter(_:x:y:sheet:)``, so one that doesn't fit is skipped
    /// without stopping the rest.
    ///
    /// ```swift
    /// screen.drawString(Array("Kills".utf8), x: 16, y: 4, sheet: pictures.characters)
    /// ```
    ///
    /// - Parameters:
    ///   - text: The character codes to draw.
    ///   - x: The left edge of the first character, in canvas pixels.
    ///   - y: The top edge of every character, in canvas pixels.
    ///   - sheet: The character sheet's palette indices.
    public mutating func drawString(_ text: some Sequence<UInt8>, x: Int, y: Int, sheet: [UInt8]) {
        var column = x
        for character in text {
            drawCharacter(character, x: column, y: y, sheet: sheet)
            column += 8
        }
    }

    /// Draws an opaque picture, as WinQuake's `Draw_Pic` does.
    ///
    /// Draws nothing when any part of the picture would fall outside the canvas.
    ///
    /// ```swift
    /// screen.drawPicture(pause, x: (screen.canvasWidth - pause.width) / 2, y: 100)
    /// ```
    ///
    /// - Parameters:
    ///   - picture: The picture to copy.
    ///   - x: The picture's left edge, in canvas pixels.
    ///   - y: The picture's top edge, in canvas pixels.
    public mutating func drawPicture(_ picture: IndexedImage, x: Int, y: Int) {
        guard contains(picture, x: x, y: y) else { return }
        if overlayScale > 1 { return blit(picture, x: x, y: y) { $0 } }
        for row in 0..<picture.height {
            let source = row * picture.width
            let target = (y + row) * width + x
            pixels.replaceSubrange(
                target..<(target + picture.width), with: picture.pixels[source..<(source + picture.width)])
        }
    }

    /// Draws a picture and leaves its index 255 pixels undrawn, as WinQuake's `Draw_TransPic` does.
    ///
    /// Draws nothing when any part of the picture would fall outside the canvas.
    ///
    /// - Parameters:
    ///   - picture: The picture to copy.
    ///   - x: The picture's left edge, in canvas pixels.
    ///   - y: The picture's top edge, in canvas pixels.
    public mutating func drawMaskedPicture(_ picture: IndexedImage, x: Int, y: Int) {
        guard contains(picture, x: x, y: y) else { return }
        if overlayScale > 1 {
            return blit(picture, x: x, y: y) { $0 == Self.transparentIndex ? nil : $0 }
        }
        for row in 0..<picture.height {
            for column in 0..<picture.width {
                let texel = picture.pixels[row * picture.width + column]
                if texel != Self.transparentIndex { pixels[(y + row) * width + x + column] = texel }
            }
        }
    }

    /// Fills a rectangle with one palette index, as WinQuake's `Draw_Fill` does.
    ///
    /// The rectangle is clipped to the screen. One that reaches the canvas's edge runs on to the
    /// screen's, so a scaled canvas leaves no uncovered rows or columns.
    ///
    /// ```swift
    /// screen.fill(x: 0, y: 0, width: screen.width, height: screen.height, color: 0)
    /// ```
    ///
    /// - Parameters:
    ///   - x: The rectangle's left edge, in canvas pixels.
    ///   - y: The rectangle's top edge, in canvas pixels.
    ///   - fillWidth: The rectangle's width, in canvas pixels.
    ///   - fillHeight: The rectangle's height, in canvas pixels.
    ///   - color: The palette index to write.
    public mutating func fill(x: Int, y: Int, width fillWidth: Int, height fillHeight: Int, color: UInt8) {
        let (left, right) = screenSpan(x, fillWidth, canvas: canvasWidth, origin: canvasOrigin.x, screen: width)
        let (top, bottom) = screenSpan(y, fillHeight, canvas: canvasHeight, origin: canvasOrigin.y, screen: height)
        guard left < right, top < bottom else { return }
        for row in top..<bottom {
            pixels.replaceSubrange(
                (row * width + left)..<(row * width + right), with: repeatElement(color, count: right - left))
        }
    }

    /// Fills a rectangle with a repeating tile aligned to the screen's origin, as WinQuake's
    /// `Draw_TileClear` does.
    ///
    /// The rectangle is clipped to the screen and handled as ``fill(x:y:width:height:color:)`` handles
    /// its own.
    ///
    /// ```swift
    /// screen.tile(backTile, x: 0, y: screenHeight - lines, width: screenWidth, height: lines)
    /// ```
    ///
    /// - Parameters:
    ///   - tile: The picture to repeat.
    ///   - x: The rectangle's left edge, in canvas pixels.
    ///   - y: The rectangle's top edge, in canvas pixels.
    ///   - tileWidth: The rectangle's width, in canvas pixels.
    ///   - tileHeight: The rectangle's height, in canvas pixels.
    public mutating func tile(_ tile: IndexedImage, x: Int, y: Int, width tileWidth: Int, height tileHeight: Int) {
        let (left, right) = screenSpan(x, tileWidth, canvas: canvasWidth, origin: canvasOrigin.x, screen: width)
        let (top, bottom) = screenSpan(y, tileHeight, canvas: canvasHeight, origin: canvasOrigin.y, screen: height)
        tileScreen(tile, left: left, top: top, right: right, bottom: bottom)
    }

    /// Fills a rectangle given in screen pixels with a repeating tile, as WinQuake's `Draw_TileClear` does.
    ///
    /// Use it for the space around the 3D view. The tile is scaled with the 2D layer and stays aligned to
    /// the canvas's corner. The rectangle is clipped to the screen; a tile with no pixels draws nothing.
    ///
    /// - Parameters:
    ///   - tile: The picture to repeat.
    ///   - left: The first column to fill, in screen pixels.
    ///   - top: The first row to fill, in screen pixels.
    ///   - right: One past the last column to fill, in screen pixels.
    ///   - bottom: One past the last row to fill, in screen pixels.
    public mutating func tileScreen(_ tile: IndexedImage, left: Int, top: Int, right: Int, bottom: Int) {
        guard tile.width > 0, tile.height > 0 else { return }
        let scale = overlayScale
        let origin = canvasOrigin
        let spanX = tile.width * scale
        let spanY = tile.height * scale
        if scale == 1 {
            return tileRows(
                tile, columns: max(0, left)..<max(max(0, left), min(width, right)),
                rows: max(0, top)..<max(max(0, top), min(height, bottom)))
        }
        for row in max(0, top)..<max(max(0, top), min(height, bottom)) {
            let sourceRow = (((row - origin.y) % spanY + spanY) % spanY / scale) * tile.width
            for column in max(0, left)..<max(max(0, left), min(width, right)) {
                pixels[row * width + column] =
                    tile.pixels[sourceRow + ((column - origin.x) % spanX + spanX) % spanX / scale]
            }
        }
    }

    /// Fills screen rows and columns with an unscaled tile, copying a run of its columns at a time.
    ///
    /// At scale 1 the canvas starts at the screen's corner, so the tile is aligned to it. The caller
    /// must have clipped `columns` and `rows` to the screen.
    ///
    /// - Parameters:
    ///   - tile: The picture to repeat; it must have at least one pixel.
    ///   - columns: The screen columns to fill.
    ///   - rows: The screen rows to fill.
    private mutating func tileRows(_ tile: IndexedImage, columns: Range<Int>, rows: Range<Int>) {
        let width = width
        pixels.withUnsafeMutableBufferPointer { pixels in
            tile.pixels.withUnsafeBufferPointer { source in
                guard let pixels = pixels.baseAddress, let source = source.baseAddress else { return }
                for row in rows {
                    let line = source + (row % tile.height) * tile.width
                    var column = columns.lowerBound
                    while column < columns.upperBound {
                        let offset = column % tile.width
                        let count = min(tile.width - offset, columns.upperBound - column)
                        (pixels + row * width + column).update(from: line + offset, count: count)
                        column += count
                    }
                }
            }
        }
    }

    /// Blacks out three pixels in four in a staggered pattern, as WinQuake's `Draw_FadeScreen` does.
    ///
    /// The menus call it to darken the screen behind them. It works on the whole screen, not the canvas,
    /// and keeps one pixel in each run of four, shifted by two on odd rows.
    public mutating func fadeScreen() {
        for row in 0..<height {
            let kept = (row & 1) << 1
            for column in 0..<width where column & 3 != kept {
                pixels[row * width + column] = 0
            }
        }
    }

    /// Draws the bottom `canvasLines` rows of the console picture across the top of the screen, as
    /// WinQuake's `Draw_ConsoleBackground` does.
    ///
    /// The picture is stretched to the screen's width in 16.16 fixed point, and its rows are chosen so the
    /// picture's bottom edge meets the console's bottom edge. On a scaled canvas a console that reaches the
    /// canvas's bottom also covers the leftover rows above the canvas. Nothing is drawn when
    /// `canvasLines` is 0 or less, or when the picture has no pixels.
    ///
    /// ```swift
    /// framebuffer.drawConsoleBackground(background, lines: framebuffer.canvasHeight)
    /// ```
    ///
    /// - Parameters:
    ///   - background: The console picture.
    ///   - canvasLines: How many canvas rows the console covers, counted from the top of the canvas.
    public mutating func drawConsoleBackground(_ background: IndexedImage, lines canvasLines: Int) {
        // The picture is stretched to the screen anyway, so a scaled canvas draws it at full resolution; a
        // console that reaches the canvas's bottom also covers the leftover rows above the canvas.
        let lines =
            overlayScale == 1 || canvasLines <= 0
            ? canvasLines
            : canvasLines >= canvasHeight ? height : canvasOrigin.y + canvasLines * overlayScale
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

    /// Draws a picture clipped to the canvas, for pictures a modern HUD lets hang over an edge.
    ///
    /// Unlike ``drawPicture(_:x:y:)``, which follows WinQuake's `Draw_Pic` and draws nothing when the
    /// picture doesn't fit, this draws the part that does.
    ///
    /// - Parameters:
    ///   - picture: The picture to copy.
    ///   - x: The picture's left edge, in canvas pixels; may be negative.
    ///   - y: The picture's top edge, in canvas pixels; may be negative.
    ///   - masked: Whether index 255 pixels are left undrawn.
    public mutating func drawClippedPicture(_ picture: IndexedImage, x: Int, y: Int, masked: Bool) {
        let left = max(0, -x)
        let right = min(picture.width, canvasWidth - x)
        let top = max(0, -y)
        let bottom = min(picture.height, canvasHeight - y)
        guard left < right, top < bottom else { return }
        for row in top..<bottom {
            for column in left..<right {
                let texel = picture.pixels[row * picture.width + column]
                guard !masked || texel != Self.transparentIndex else { continue }
                if overlayScale > 1 {
                    plot(x + column, y + row, texel)
                } else {
                    pixels[(y + row) * width + x + column] = texel
                }
            }
        }
    }

    /// Draws part of a picture stretched into a rectangle, taking the nearest texel.
    ///
    /// This does the job of QuakeWorld's `Draw_SubPic` (`QW/client/draw.c`), with stretching added; WinQuake
    /// has no such function. The rectangle is clipped to the screen. On a scaled canvas it is drawn
    /// straight onto the screen's pixels at full resolution. Nothing is drawn when any of the four sizes
    /// is 0 or less.
    ///
    /// - Parameters:
    ///   - picture: The picture to read from.
    ///   - source: The part of the picture to draw, in the picture's pixels.
    ///   - x: The rectangle's left edge, in canvas pixels.
    ///   - y: The rectangle's top edge, in canvas pixels.
    ///   - drawWidth: The rectangle's width, in canvas pixels.
    ///   - drawHeight: The rectangle's height, in canvas pixels.
    public mutating func drawStretchedPart(
        _ picture: IndexedImage, source: PixelRect, x: Int, y: Int, width drawWidth: Int, height drawHeight: Int
    ) {
        guard source.width > 0, source.height > 0, drawWidth > 0, drawHeight > 0 else { return }
        if overlayScale > 1 {
            // Stretched anyway, so drawn straight onto the screen's pixels.
            let scale = overlayScale
            let origin = canvasOrigin
            let screenRect = PixelRect(
                x: origin.x + x * scale, y: origin.y + y * scale, width: drawWidth * scale, height: drawHeight * scale)
            overlayScale = 1
            defer { overlayScale = scale }
            return drawStretchedPart(
                picture, source: source, x: screenRect.x, y: screenRect.y, width: screenRect.width,
                height: screenRect.height)
        }
        for row in 0..<drawHeight where y + row >= 0 && y + row < height {
            let sourceRow = min(source.y + row * source.height / drawHeight, picture.height - 1)
            for column in 0..<drawWidth where x + column >= 0 && x + column < width {
                let sourceColumn = min(source.x + column * source.width / drawWidth, picture.width - 1)
                pixels[(y + row) * width + x + column] = picture.pixels[sourceRow * picture.width + sourceColumn]
            }
        }
    }

    /// Returns `true` if a picture drawn at `x` and `y` lies wholly inside the canvas; otherwise, `false`.
    ///
    /// - Parameters:
    ///   - picture: The picture to test.
    ///   - x: The picture's left edge, in canvas pixels.
    ///   - y: The picture's top edge, in canvas pixels.
    /// - Returns: Whether the picture fits.
    private func contains(_ picture: IndexedImage, x: Int, y: Int) -> Bool {
        x >= 0 && y >= 0 && x + picture.width <= canvasWidth && y + picture.height <= canvasHeight
    }

    /// Writes one canvas pixel as an `overlayScale`-square block of screen pixels.
    ///
    /// - Parameters:
    ///   - x: The pixel's column, in canvas pixels.
    ///   - y: The pixel's row, in canvas pixels.
    ///   - index: The palette index to write.
    @inline(__always)
    private mutating func plot(_ x: Int, _ y: Int, _ index: UInt8) {
        let scale = overlayScale
        let origin = canvasOrigin
        let left = origin.x + x * scale
        var start = (origin.y + y * scale) * width + left
        for _ in 0..<scale {
            for column in 0..<scale { pixels[start + column] = index }
            start += width
        }
    }

    /// Draws a picture that fits on the canvas, each texel scaled up to a block.
    ///
    /// - Parameters:
    ///   - picture: The picture to draw.
    ///   - x: The picture's left edge, in canvas pixels.
    ///   - y: The picture's top edge, in canvas pixels.
    ///   - shade: Called with each texel's index; returns the index to draw, or `nil` to skip the texel.
    private mutating func blit(_ picture: IndexedImage, x: Int, y: Int, shade: (UInt8) -> UInt8?) {
        for row in 0..<picture.height {
            for column in 0..<picture.width {
                if let index = shade(picture.pixels[row * picture.width + column]) {
                    plot(x + column, y + row, index)
                }
            }
        }
    }

    /// Returns a span of the canvas as screen pixels, clipped to the screen.
    ///
    /// A span that reaches the canvas's edge runs on to the screen's, so fills and tiles also cover the
    /// rows and columns left over when the screen isn't a whole number of scaled pixels.
    ///
    /// - Parameters:
    ///   - start: The span's first canvas pixel; may be negative.
    ///   - length: The span's length in canvas pixels.
    ///   - canvas: The canvas's size along this axis, in canvas pixels.
    ///   - origin: Where the canvas starts along this axis, in screen pixels.
    ///   - screen: The screen's size along this axis, in screen pixels.
    /// - Returns: The span's first screen pixel and one past its last. The end can be less than the start
    ///   when the span lies off the screen.
    private func screenSpan(_ start: Int, _ length: Int, canvas: Int, origin: Int, screen: Int) -> (Int, Int) {
        let scale = overlayScale
        let lower = start <= 0 ? 0 : min(screen, origin + start * scale)
        let upper = start + length >= canvas ? screen : max(0, origin + (start + length) * scale)
        return (lower, upper)
    }
}
