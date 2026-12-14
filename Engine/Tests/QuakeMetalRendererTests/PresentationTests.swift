// SPDX-License-Identifier: GPL-2.0-or-later
import Metal
import QuakeAssets
import QuakeClient
import QuakeSoftwareRenderer
import QuakeTestSupport
import Testing

@testable import QuakeMetalRenderer

/// T7.3 and A7.1: what reaches the screen is the palette's colour for each index, and the records Swift
/// hands the GPU have the layout the shader compiler gives them.
@Suite(
    "Metal presentation and layouts", .tags(.retailData),
    .enabled(if: MetalTestSupport.isAvailable, "needs a GPU and Game Files/id1"))
@MainActor
struct PresentationTests {
    @Test("T7.3: all 256 palette entries read back from the drawable")
    func paletteReadBack() throws {
        let renderer = try CalibrationRoomTests.renderer()
        let assets = try MetalTestSupport.assets()
        let palette = MetalTestSupport.paletteBytes(assets.palette)
        let grid = Self.indexGrid()
        let target = try OffscreenPresentationTarget(device: renderer.device, width: 320, height: 240)
        #expect(
            try renderer.renderCalibration(grid, camera: CalibrationRoomTests.camera, palette: palette, to: target)
                == .rendered)
        renderer.waitUntilIdle()
        let pixels = target.pixels()
        var wrong: [Int] = []
        for index in 0..<256 {
            let (u, v) = Self.cellCentre(index)
            // The 4:3 target is 320 by 240, so each screen row is 1.2 drawable rows.
            let pixel = pixels[Int(Float(v) * 1.2 + 0.5) * 320 + u]
            let red = UInt8((pixel >> 16) & 0xFF)
            let green = UInt8((pixel >> 8) & 0xFF)
            let blue = UInt8(pixel & 0xFF)
            if [red, green, blue] != Array(palette[(index * 3)..<(index * 3 + 3)]) || pixel >> 24 != 0xFF {
                wrong.append(index)
            }
        }
        #expect(wrong.isEmpty, "entries shown in the wrong colour: \(wrong)")
    }

    @Test("A7.1: Swift and MSL agree on every record's size, alignment and field offsets")
    func layouts() throws {
        let probed = try CalibrationRoomTests.renderer().probeShaderLayouts()
        let expected = ShaderLayout.records.reduce(0) { $0 + $1.valueCount }
        try #require(probed.count == expected, "LayoutProbe.metal and ShaderLayout.records list different fields")
        var next = 0
        for record in ShaderLayout.records {
            let values = probed[next..<(next + record.valueCount)].map(Int.init)
            next += record.valueCount
            #expect(values[0] == record.size, "\(record.name) size")
            #expect(values[1] == record.alignment, "\(record.name) alignment")
            #expect(Array(values.dropFirst(2)) == record.offsets, "\(record.name) offsets")
        }
    }

    /// A 16 by 16 grid of panels on a wall 256 units away, one per palette index, each well inside its own
    /// 20 by 12.5 pixel cell.
    static func indexGrid() -> [CalibrationPanel] {
        let projection = ViewProjection(viewSize: 120, fieldOfView: 90, intermission: false)
        return (0..<256).map { index in
            let (u, v) = cellCentre(index)
            let y = (projection.xCenter - Float(u)) / projection.xScale * 256
            let z = (projection.yCenter - Float(v)) / projection.yScale * 256
            return CalibrationRoomTests.panel(
                x: 256, y: (y - 12)...(y + 12), z: (z - 8)...(z + 8), facing: [-1, 0, 0], index: UInt8(index),
                number: index + 1)
        }
    }

    /// The screen pixel at the middle of an index's cell.
    static func cellCentre(_ index: Int) -> (Int, Int) {
        (10 + 20 * (index % 16), Int(6.25 + 12.5 * Float(index / 16)))
    }
}
