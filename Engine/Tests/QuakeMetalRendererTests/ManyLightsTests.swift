// SPDX-License-Identifier: GPL-2.0-or-later
import Metal
import QuakeMetalRenderer
import QuakeTestSupport
import Testing

@testable import QuakeClient

/// The extended profile has 64 dynamic lights (`MAX_DLIGHTS` in vkQuake's client.h), and every one must shine.
@Suite(
    "Many dynamic lights", .tags(.retailData),
    .enabled(if: MetalTestSupport.isAvailable, "needs a GPU and Game Files/id1")
)
@MainActor
struct ManyLightsTests {
    /// Draws one frame of a retail demo with the given lights in place of its own.
    ///
    /// - Parameter lights: The frame's lights, given the view's origin, in slot order.
    /// - Returns: The palette indices of the whole screen.
    private func screen(lights: (SIMD3<Float>) -> [DynamicLight]) throws -> [UInt8] {
        let assets = try MetalTestSupport.assets()
        let renderer = try MetalRenderer(assets: assets)
        renderer.keepsTargets = true
        let target = try OffscreenPresentationTarget(device: renderer.device, width: 320, height: 240)
        var screen: [UInt8] = []
        try MetalTestSupport.playDemo("demo1", assets: assets) { frame in
            guard frame.number == 32 else { return true }
            var lit = frame
            lit.lights = lights(frame.camera.origin)
            try renderer.render(lit, to: target)
            renderer.waitUntilIdle()
            screen = try renderer.readTargets().screen
            return false
        }
        return screen
    }

    @Test("A light in any slot up to 64 draws as it does in the first", arguments: [31, 32, 40, 63])
    func lateSlotsShine(slot: Int) throws {
        func light(at origin: SIMD3<Float>) -> DynamicLight {
            var light = DynamicLight()
            light.origin = origin
            light.radius = 400
            light.dieTime = .infinity
            return light
        }
        let dark = try screen { _ in [] }
        let first = try screen { [light(at: $0)] }
        // The slots before it hold lights too small to reach anything.
        let late = try screen { Array(repeating: DynamicLight(), count: slot) + [light(at: $0)] }
        #expect(dark != first)
        #expect(late == first)
    }
}
