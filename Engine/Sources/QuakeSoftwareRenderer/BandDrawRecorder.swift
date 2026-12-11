// SPDX-License-Identifier: GPL-2.0-or-later
// R_DrawEntitiesOnList, R_DrawViewModel and R_DrawParticles (id Software's WinQuake r_main.c and r_part.c)
// draw each model's triangles, each sprite and each particle straight to the screen on one thread. The port
// keeps each triangle row and point, each sprite span and each row of a particle, filed by the band of rows it
// falls in, and the bands then draw their own in the order they were made (ScreenBand.swift). Every pixel sees
// the same writes in the same order, so the picture does not change.

/// The model rows and points, sprite spans and particle rows made since the last flush, filed by row band.
struct BandDrawRecorder: AliasDrawTarget, SpriteDrawTarget, Sendable {
    enum Command: Sendable {
        case span(AliasSpanRun, setup: Int)
        case pixel(offset: Int, depth: Int32, texel: Int, colormapRow: Int, setup: Int)
        case spriteSpan(SpriteSpan, start: Int, sprite: Int)
        /// One row of a particle's square: `count` pixels from `start`.
        case particleRow(start: Int, count: Int, depth: Int32, color: UInt8)
    }

    private(set) var rowWidth = 0
    private(set) var pixelCount = 0
    /// The bands of the screen's rows, top first.
    private(set) var bands: [Range<Int32>] = []
    private var bandOfRow: [Int] = []
    /// Each model's setup, by the number its commands carry.
    private var setups: [AliasDrawSetup] = []
    private var commands: [[Command]] = []
    private var sprites: [SpriteDraw] = []
    private var isHoldingParticles = false

    var isEmpty: Bool { setups.isEmpty && sprites.isEmpty && !isHoldingParticles }

    /// Matches the recorder to a screen of `width` by `height`; the bands are cut afresh when it changes.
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

    /// The setup the model commands that follow draw with, until the next call.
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

    mutating func drawAliasSpan(_ run: AliasSpanRun, setup: AliasDrawSetup) {
        file(.span(run, setup: setups.count - 1), at: run.destination)
    }

    mutating func drawAliasPixel(at offset: Int, depth: Int32, texel: Int, colormapRow: Int, setup: AliasDrawSetup) {
        file(
            .pixel(offset: offset, depth: depth, texel: texel, colormapRow: colormapRow, setup: setups.count - 1),
            at: offset)
    }

    mutating func beginSprite(_ sprite: SpriteDraw) {
        sprites.append(sprite)
    }

    mutating func drawSpriteSpan(_ span: SpriteSpan, start: Int, sprite: SpriteDraw) {
        guard !sprites.isEmpty else { return }
        file(.spriteSpan(span, start: start, sprite: sprites.count - 1), at: start, checksSetup: false)
    }

    /// D_DrawParticle's square, a row at a time, once it is known to lie on the screen.
    mutating func drawParticle(column: Int, row: Int, size: Int, depth: Int32, color: UInt8) {
        guard column >= 0, row >= 0, (row + size - 1) * rowWidth + column + size <= pixelCount else { return }
        isHoldingParticles = true
        for line in row..<(row + size) {
            let start = line * rowWidth + column
            file(.particleRow(start: start, count: size, depth: depth, color: color), at: start, checksSetup: false)
        }
    }

    private mutating func file(_ command: Command, at offset: Int, checksSetup: Bool = true) {
        guard !checksSetup || !setups.isEmpty, rowWidth > 0 else { return }
        let row = offset / rowWidth
        guard bandOfRow.indices.contains(row) else { return }
        commands[bandOfRow[row]].append(command)
    }

    /// Draws band `index`'s commands, in the order they were made.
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
