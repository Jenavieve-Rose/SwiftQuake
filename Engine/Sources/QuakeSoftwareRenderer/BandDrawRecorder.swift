// SPDX-License-Identifier: GPL-2.0-or-later
// R_DrawEntitiesOnList, R_DrawViewModel and R_DrawParticles (id Software's WinQuake r_main.c and r_part.c)
// draw each model's triangles, each sprite and each particle straight to the screen on one thread. The port
// keeps each triangle row and point, each sprite span and each row of a particle, filed by the band of rows it
// falls in, and the bands then draw their own in the order they were made (ScreenBand.swift). Every pixel sees
// the same writes in the same order, so the picture does not change.

/// The model rows and points, sprite spans and particle rows made since the last flush, filed by row band.
///
/// The rasterizers for alias models, sprites and particles write to this instead of the screen. It cuts the
/// screen into bands of rows and files each row or point under the band its first pixel is in. The
/// renderer then draws every band's commands on its own core (``IndexedFramebuffer/withBands(_:_:)``),
/// each in the order it was made, so every pixel sees the same writes in the same order as if they had been
/// drawn at once.
///
/// A frame uses it in four steps: ``prepare(width:height:)`` sizes the bands, the rasterizers record into it
/// (through ``AliasDrawTarget`` and ``SpriteDrawTarget``, and ``drawParticle(column:row:size:depth:color:)``),
/// ``draw(band:into:)`` plays one band back, and ``removeAll()`` empties it for the next flush. A model's
/// skin and colormap are kept once in ``begin(_:)``, and each command refers to them by number.
///
/// ```swift
/// bandDraws.prepare(width: framebuffer.width, height: framebuffer.height)
/// bandDraws.begin(setup)
/// // The rasterizers record rows into &bandDraws.
/// let draws = bandDraws
/// framebuffer.withBands(draws.bands) { index, band in draws.draw(band: index, into: band) }
/// bandDraws.removeAll()
/// ```
struct BandDrawRecorder: AliasDrawTarget, SpriteDrawTarget, Sendable {
    /// One thing to draw, filed under the band that holds its first pixel.
    ///
    /// The recorder makes one for each row or point the rasterizers hand it, and ``draw(band:into:)``
    /// replays them. A model's or sprite's command carries only the number of its setup or sprite, so the
    /// skin and colormap are stored once and not for every row.
    ///
    /// ```swift
    /// let command = BandDrawRecorder.Command.particleRow(start: 6_420, count: 2, depth: depth, color: 15)
    /// ```
    enum Command: Sendable {
        /// One row of an alias model's triangle.
        ///
        /// `setup` is the number of the model's setup in the recorder, in the order ``begin(_:)`` was called.
        case span(AliasSpanRun, setup: Int)

        /// One point of an alias model.
        ///
        /// - `offset`: The pixel's position in the screen.
        /// - `depth`: The point's inverse depth, on the depth buffer's scale.
        /// - `texel`: The offset of the point's texel in the skin.
        /// - `colormapRow`: The offset of the colormap row that shades the texel: the row times 256.
        /// - `setup`: The number of the model's setup in the recorder.
        case pixel(offset: Int, depth: Int32, texel: Int, colormapRow: Int, setup: Int)

        /// One span of a sprite.
        ///
        /// `start` is the offset of the span's first pixel in the screen, and `sprite` is the number of the
        /// sprite in the recorder, in the order ``beginSprite(_:)`` was called.
        case spriteSpan(SpriteSpan, start: Int, sprite: Int)

        /// One row of a particle's square: `count` pixels from `start`.
        case particleRow(start: Int, count: Int, depth: Int32, color: UInt8)
    }

    /// The number of pixels from one row of the screen to the next, set by ``prepare(width:height:)``.
    private(set) var rowWidth = 0

    /// The number of pixels on the screen, set by ``prepare(width:height:)``.
    private(set) var pixelCount = 0

    /// The bands of the screen's rows, top first.
    private(set) var bands: [Range<Int32>] = []

    /// The index in ``bands`` of the band that holds each row of the screen.
    private var bandOfRow: [Int] = []

    /// Each model's setup, by the number its commands carry.
    private var setups: [AliasDrawSetup] = []

    /// The commands of each band, in the order they were made.
    private var commands: [[Command]] = []

    /// Each sprite recorded, by the number its spans carry.
    private var sprites: [SpriteDraw] = []

    /// A Boolean value that indicates whether any particle row has been recorded since the last flush.
    private var isHoldingParticles = false

    /// A Boolean value that indicates whether nothing has been recorded since the last flush.
    var isEmpty: Bool { setups.isEmpty && sprites.isEmpty && !isHoldingParticles }

    /// Matches the recorder to a screen of `width` by `height`; the bands are cut afresh when it changes.
    ///
    /// Nothing happens if the screen is the size it was prepared for, so it's cheap to call before each
    /// kind of drawing.
    ///
    /// - Parameters:
    ///   - width: The number of pixels from one row of the screen to the next.
    ///   - height: The number of rows on the screen.
    mutating func prepare(width: Int, height: Int) {
        guard width != rowWidth || width * height != pixelCount else { return }
        rowWidth = width
        pixelCount = width * height
        bands = IndexedFramebuffer.bands(for: 0..<height)
        bandOfRow = Array(repeating: 0, count: height)
        for (band, rows) in bands.enumerated() {
            for row in rows { bandOfRow[Int(row)] = band }
        }
        commands = Array(repeating: [], count: bands.count)
    }

    /// Starts a model: the rows and points recorded next use `setup`, until the next call.
    ///
    /// - Parameter setup: The skin and colormap of the model about to be recorded.
    mutating func begin(_ setup: AliasDrawSetup) {
        setups.append(setup)
    }

    /// Forgets every command, keeping the storage for the next frame.
    mutating func removeAll() {
        setups.removeAll(keepingCapacity: true)
        sprites.removeAll(keepingCapacity: true)
        isHoldingParticles = false
        for band in commands.indices { commands[band].removeAll(keepingCapacity: true) }
    }

    /// Records one row of a triangle under the band that holds its first pixel.
    ///
    /// The row draws with the setup of the latest ``begin(_:)``, so `setup` isn't kept.
    ///
    /// - Parameters:
    ///   - run: The row: where it starts, how long it is, and what it carries across.
    ///   - setup: The setup of the model the row belongs to, which ``begin(_:)`` has already recorded.
    mutating func drawAliasSpan(_ run: AliasSpanRun, setup: AliasDrawSetup) {
        file(.span(run, setup: setups.count - 1), at: run.destination)
    }

    /// Records one point of a model under the band that holds its row.
    ///
    /// The point draws with the setup of the latest ``begin(_:)``, so `setup` isn't kept.
    ///
    /// - Parameters:
    ///   - offset: The pixel's position in the screen: its row times ``rowWidth``, plus its column.
    ///   - depth: The point's inverse depth, on the depth buffer's scale.
    ///   - texel: The offset of the point's texel in the skin.
    ///   - colormapRow: The offset of the colormap row that shades the texel: the row times 256.
    ///   - setup: The setup of the model the point belongs to, which ``begin(_:)`` has already recorded.
    mutating func drawAliasPixel(at offset: Int, depth: Int32, texel: Int, colormapRow: Int, setup: AliasDrawSetup) {
        file(
            .pixel(offset: offset, depth: depth, texel: texel, colormapRow: colormapRow, setup: setups.count - 1),
            at: offset)
    }

    /// Starts a sprite: the spans recorded next belong to it.
    ///
    /// - Parameter sprite: The sprite's image and gradients.
    mutating func beginSprite(_ sprite: SpriteDraw) {
        sprites.append(sprite)
    }

    /// Records one span of the sprite that ``beginSprite(_:)`` started, under the band that holds its row.
    ///
    /// Nothing is recorded if no sprite has been started.
    ///
    /// - Parameters:
    ///   - span: The span's first column and row, and its length in pixels.
    ///   - start: The index of the span's first pixel: the row times ``rowWidth`` plus the column.
    ///   - sprite: The sprite the span belongs to, which ``beginSprite(_:)`` has already recorded.
    mutating func drawSpriteSpan(_ span: SpriteSpan, start: Int, sprite: SpriteDraw) {
        guard !sprites.isEmpty else { return }
        file(.spriteSpan(span, start: start, sprite: sprites.count - 1), at: start, checksSetup: false)
    }

    /// Records a particle's square, a row at a time, once it is known to lie on the screen.
    ///
    /// This is the drawing step of WinQuake's `D_DrawParticle` (`d_part.c`). Nothing is recorded if the
    /// square starts at a negative column or row, or reaches past the last pixel of the screen. Each pixel
    /// of the square draws only if its depth is at least the depth buffer's.
    ///
    /// ```swift
    /// bandDraws.drawParticle(column: 100, row: 60, size: 2, depth: depth, color: 15)
    /// ```
    ///
    /// - Parameters:
    ///   - column: The square's left column, in pixels.
    ///   - row: The square's top row, in pixels.
    ///   - size: The length of the square's side, in pixels.
    ///   - depth: The particle's inverse depth, on the depth buffer's scale.
    ///   - color: The palette index the square is drawn in.
    mutating func drawParticle(column: Int, row: Int, size: Int, depth: Int32, color: UInt8) {
        guard column >= 0, row >= 0, (row + size - 1) * rowWidth + column + size <= pixelCount else { return }
        isHoldingParticles = true
        for line in row..<(row + size) {
            let start = line * rowWidth + column
            file(.particleRow(start: start, count: size, depth: depth, color: color), at: start, checksSetup: false)
        }
    }

    /// Files a command under the band that holds the row of `offset`, if the row is on the screen.
    ///
    /// - Parameters:
    ///   - command: The command to record.
    ///   - offset: The screen offset of the command's first pixel.
    ///   - checksSetup: Whether a model's setup must already have been recorded. It is `false` for sprite
    ///     and particle commands, which don't use one.
    private mutating func file(_ command: Command, at offset: Int, checksSetup: Bool = true) {
        guard !checksSetup || !setups.isEmpty, rowWidth > 0 else { return }
        let row = offset / rowWidth
        guard bandOfRow.indices.contains(row) else { return }
        commands[bandOfRow[row]].append(command)
    }

    /// Draws band `index`'s commands into `band`, in the order they were made.
    ///
    /// It only reads the recorder, so every band can draw at once on its own core.
    ///
    /// ```swift
    /// framebuffer.withBands(draws.bands) { index, band in draws.draw(band: index, into: band) }
    /// ```
    ///
    /// - Parameters:
    ///   - index: The band's position in ``bands``.
    ///   - band: The band's view of the screen's pixels and depth buffer.
    func draw(band index: Int, into band: ScreenBand) {
        var band = band
        for command in commands[index] {
            switch command {
            case .span(let run, let setup):
                run.draw(setup: setups[setup], into: &band)
            case .pixel(let offset, let depth, let texel, let colormapRow, let setup):
                band.drawTestedAliasPixel(
                    at: offset, depth: depth, texel: texel, colormapRow: colormapRow, setup: setups[setup])
            case .spriteSpan(let span, let start, let sprite):
                sprites[sprite].draw(span, start: start, into: &band)
            case .particleRow(let start, let count, let depth, let color):
                for offset in start..<(start + count) where Int32(band.depth[offset]) <= depth {
                    band.depth[offset] = Int16(truncatingIfNeeded: depth)
                    band.pixels[offset] = color
                }
            }
        }
    }
}
