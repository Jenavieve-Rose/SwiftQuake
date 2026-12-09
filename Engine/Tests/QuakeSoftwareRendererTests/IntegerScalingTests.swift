// SPDX-License-Identifier: GPL-2.0-or-later
// Chunk 8.6: the software screen scaled by whole numbers with square pixels, centred in the window.
import QuakeSoftwareRenderer
import Testing

@Suite("Integer scaling")
struct IntegerScalingTests {
    @Test(
        "The largest whole multiple of 320 by 200 that fits, centred, every pixel the same square", arguments: [1.0, 2])
    func wholeMultiples(scale: Double) {
        let windows: [(width: Double, height: Double)] = [
            (960, 600), (1000, 700), (1440, 900), (1728, 1117), (400, 260),
        ]
        for window in windows {
            let layout = PresentationLayout(
                pointWidth: window.width, pointHeight: window.height, backingScale: scale, scaling: .integer)
            let multiple = min(layout.drawableWidth / 320, layout.drawableHeight / 200)
            #expect(layout.imageRect.width == 320 * multiple)
            #expect(layout.imageRect.height == 200 * multiple)
            #expect(layout.pixelPitch == SIMD2(Double(multiple), Double(multiple)))
            #expect(abs((layout.drawableWidth - layout.imageRect.width) - 2 * layout.imageRect.x) <= 1)
            #expect(abs((layout.drawableHeight - layout.imageRect.height) - 2 * layout.imageRect.y) <= 1)
        }
    }

    @Test("A window exactly three times the screen is filled")
    func exactFit() {
        let layout = PresentationLayout(pointWidth: 960, pointHeight: 600, backingScale: 1, scaling: .integer)
        #expect(layout.imageRect == PixelRect(x: 0, y: 0, width: 960, height: 600))
    }

    @Test("A window smaller than the screen falls back to the aspect-correct fit")
    func tooSmall() {
        let integer = PresentationLayout(pointWidth: 300, pointHeight: 180, backingScale: 1, scaling: .integer)
        let aspect = PresentationLayout(pointWidth: 300, pointHeight: 180, backingScale: 1)
        #expect(integer.imageRect == aspect.imageRect)
    }
}
