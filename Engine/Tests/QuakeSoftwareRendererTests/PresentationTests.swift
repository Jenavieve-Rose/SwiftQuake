// SPDX-License-Identifier: GPL-2.0-or-later
import Metal
import QuakeSoftwareRenderer
import Testing

/// The 320 by 200 screen keeps its 4:3 shape and sharp pixels in any window at any backing scale.
@Suite("Presentation")
struct PresentationTests {
    /// Window sizes in points: 4:3, wider, taller, the original size, and an awkward odd size.
    static let windows: [(width: Double, height: Double)] = [
        (640, 480), (1280, 600), (500, 900), (320, 200), (853, 479),
    ]
    static let scales: [Double] = [1, 1.5, 2, 3]

    @Test("The image is the largest centred 4:3 rectangle, pixels 1.2 times taller than wide", arguments: scales)
    func pixelPitch(scale: Double) {
        for window in Self.windows {
            let layout = PresentationLayout(pointWidth: window.width, pointHeight: window.height, backingScale: scale)
            let rect = layout.imageRect
            #expect(layout.drawableWidth == Int((window.width * scale).rounded()))
            #expect(layout.drawableHeight == Int((window.height * scale).rounded()))
            #expect(rect.x >= 0 && rect.y >= 0 && rect.right <= layout.drawableWidth)
            #expect(rect.bottom <= layout.drawableHeight)
            #expect(rect.width == layout.drawableWidth || rect.height == layout.drawableHeight, "not the largest fit")
            #expect(abs((layout.drawableWidth - rect.width) - 2 * rect.x) <= 1, "not centred across")
            #expect(abs((layout.drawableHeight - rect.height) - 2 * rect.y) <= 1, "not centred down")
            #expect(abs(Double(rect.width) / Double(rect.height) - 4.0 / 3) < 2.0 / Double(rect.height))
            let pitch = layout.pixelPitch
            #expect(abs(pitch.y / pitch.x - 1.2) < 0.01, "pitch \(pitch) at \(window) × \(scale)")
        }
    }

    @Test("Resizing scales the image with the window and the backing scale")
    func resizing() {
        let small = PresentationLayout(pointWidth: 640, pointHeight: 480, backingScale: 1)
        let retina = PresentationLayout(pointWidth: 640, pointHeight: 480, backingScale: 2)
        let larger = PresentationLayout(pointWidth: 1280, pointHeight: 960, backingScale: 1)
        #expect(small.imageRect == PixelRect(x: 0, y: 0, width: 640, height: 480))
        #expect(retina.imageRect == larger.imageRect)
        #expect(retina.pixelPitch == SIMD2(4, 4.8))
        let wide = PresentationLayout(pointWidth: 1000, pointHeight: 480, backingScale: 2)
        #expect(wide.imageRect == PixelRect(x: 360, y: 0, width: 1280, height: 960))
        #expect(wide.screenPixel(atDrawableX: 359, y: 100) == nil)
        #expect(wide.screenPixel(atDrawableX: 360, y: 0).map { [$0.x, $0.y] } == [0, 0])
        #expect(wide.screenPixel(atDrawableX: 1639, y: 959).map { [$0.x, $0.y] } == [319, 199])
    }

    @Test(
        "The GPU shows every screen pixel in its palette colour, as a block of the layout's pitch",
        .enabled(if: MTLCreateSystemDefaultDevice() != nil, "needs a Metal device"),
        arguments: [(400.0, 300.0, 1.0), (500.0, 250.0, 2.0), (333.0, 260.0, 3.0)])
    @MainActor
    func presentsThroughPalette(width: Double, height: Double, scale: Double) throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let presenter = try PalettePresenter(device: device)
        var screen = IndexedFramebuffer(width: 320, height: 200)
        screen.pixels = (0..<64_000).map { UInt8(truncatingIfNeeded: ($0 % 320) ^ ($0 / 320 * 7)) }
        let palette = (0..<768).map { UInt8(truncatingIfNeeded: $0 * 37 + 11) }
        presenter.upload(screen, palette: palette)

        let layout = PresentationLayout(pointWidth: width, pointHeight: height, backingScale: scale)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: PalettePresenter.pixelFormat, width: layout.drawableWidth, height: layout.drawableHeight,
            mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        let target = try #require(device.makeTexture(descriptor: descriptor))
        try Self.draw(presenter, into: target, layout: layout)

        let rowBytes = layout.drawableWidth * 4
        var texels = [UInt8](repeating: 0, count: rowBytes * layout.drawableHeight)
        texels.withUnsafeMutableBytes { bytes in
            if let base = bytes.baseAddress {
                target.getBytes(
                    base, bytesPerRow: rowBytes,
                    from: MTLRegionMake2D(0, 0, layout.drawableWidth, layout.drawableHeight), mipmapLevel: 0)
            }
        }
        func shown(_ x: Int, _ y: Int) -> [UInt8] { Array(texels[(y * rowBytes + x * 4)..<(y * rowBytes + x * 4 + 3)]) }
        // The centre of every screen pixel shows its colour; sampling at centres avoids the exact block edges,
        // where either neighbour is a correct answer.
        var mismatches = 0
        let rect = layout.imageRect
        let pitch = layout.pixelPitch
        for row in 0..<200 {
            for column in 0..<320 {
                let x = rect.x + Int((Double(column) + 0.5) * pitch.x)
                let y = rect.y + Int((Double(row) + 0.5) * pitch.y)
                let index = Int(screen.pixels[row * 320 + column])
                if shown(x, y) != [palette[index * 3 + 2], palette[index * 3 + 1], palette[index * 3]] {
                    mismatches += 1
                }
            }
        }
        // Outside the image the drawable is black.
        for y in stride(from: 0, to: layout.drawableHeight, by: 7) {
            for x in stride(from: 0, to: layout.drawableWidth, by: 7)
            where layout.screenPixel(atDrawableX: x, y: y) == nil && shown(x, y) != [0, 0, 0] {
                mismatches += 1
            }
        }
        #expect(mismatches == 0, "\(mismatches) sampled drawable pixels show the wrong colour")
    }

    /// Encodes the presenter into `target` on a Metal 4 queue and waits for the GPU.
    @MainActor
    private static func draw(_ presenter: PalettePresenter, into target: any MTLTexture, layout: PresentationLayout)
        throws
    {
        let device = presenter.device
        let queue = try device.makeMTL4CommandQueue(descriptor: MTL4CommandQueueDescriptor())
        let allocator = try #require(device.makeCommandAllocator())
        let commands = try #require(device.makeCommandBuffer())
        let residency = try device.makeResidencySet(descriptor: MTLResidencySetDescriptor())
        residency.addAllocation(target)
        residency.commit()
        commands.beginCommandBuffer(allocator: allocator)
        presenter.encode(into: commands, target: target, layout: layout)
        commands.useResidencySets([presenter.residencySet, residency])
        commands.endCommandBuffer()
        let done = DispatchSemaphore(value: 0)
        let options = MTL4CommitOptions()
        options.addFeedbackHandler { _ in done.signal() }
        queue.commit([commands], options: options)
        done.wait()
    }
}
