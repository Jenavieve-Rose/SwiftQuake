// SPDX-License-Identifier: GPL-2.0-or-later
import CoreGraphics
import Testing

@testable import SwiftQuake

@Suite("Window fit")
struct WindowFitTests {
    private let roomy = CGSize(width: 3000, height: 2000)

    @Test("A 320 by 200 mode shown 4:3 steps by 160 by 120 points on Retina, 320 by 240 without")
    func units() {
        #expect(WindowFit(pixelWidth: 320, pixelHeight: 240, backingScale: 2).unit == CGSize(width: 160, height: 120))
        #expect(WindowFit(pixelWidth: 320, pixelHeight: 240, backingScale: 1).unit == CGSize(width: 320, height: 240))
    }

    @Test("The smallest multiple covers 320 by 200 points")
    func smallest() {
        let retina = WindowFit(pixelWidth: 320, pixelHeight: 240, backingScale: 2)
        #expect(retina.smallestMultiple == 2)
        #expect(retina.size(multiple: 2) == CGSize(width: 320, height: 240))
        #expect(WindowFit(pixelWidth: 640, pixelHeight: 480, backingScale: 1).smallestMultiple == 1)
    }

    @Test("The launch size of 960 by 600 becomes 800 by 600, a whole multiple of the 4:3 screen")
    func nearest() {
        let fit = WindowFit(pixelWidth: 320, pixelHeight: 240, backingScale: 2)
        let multiple = fit.multiple(near: CGSize(width: 960, height: 600), fitting: roomy)
        #expect(fit.size(multiple: multiple) == CGSize(width: 800, height: 600))
    }

    @Test("The window never grows past the space on screen")
    func fitsScreen() {
        let fit = WindowFit(pixelWidth: 320, pixelHeight: 240, backingScale: 2)
        let space = CGSize(width: 1512, height: 900)
        let multiple = fit.multiple(near: CGSize(width: 4000, height: 3000), fitting: space)
        #expect(multiple == 7)
        #expect(fit.size(multiple: multiple).height <= space.height)
    }

    @Test("Square pixels: 320 by 200 at whole multiples")
    func integerScaling() {
        let fit = WindowFit(pixelWidth: 320, pixelHeight: 200, backingScale: 2)
        let multiple = fit.multiple(near: CGSize(width: 960, height: 600), fitting: roomy)
        #expect(fit.size(multiple: multiple) == CGSize(width: 960, height: 600))
    }
}
