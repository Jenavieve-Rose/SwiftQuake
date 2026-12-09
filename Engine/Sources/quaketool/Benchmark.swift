// SPDX-License-Identifier: GPL-2.0-or-later
// `timedemo` timing for 10.3, after id Software's WinQuake cl_demo.c (CL_TimeDemo_f, CL_FinishTimeDemo): the
// demo plays one message per host frame as fast as it can, and each frame here is timed on its own, from
// reading the demo to the GPU finishing the picture, so the percentiles show the slow frames a mean hides.
import Foundation
import QuakeAssets
import QuakeClient
import QuakeHost
import QuakeMetalRenderer
import QuakeSoftwareRenderer

/// One timedemo run through one renderer.
@MainActor
struct Benchmark {
    struct Configuration: Sendable {
        var demo: String
        var backend: GameDisplay.Backend
        /// The software renderer's video mode.
        var screen: ScreenGeometry
        /// The window the picture is drawn into.
        var targetWidth: Int
        var targetHeight: Int
        var resolution: RenderResolution
        var repeats: Int
    }

    let configuration: Configuration

    /// One row: the run's settings, its frame count, the mean rate and the frame-time percentiles in ms.
    func run(assets: GameAssets) throws -> String {
        let display = try GameDisplay(assets: assets, backend: configuration.backend)
        display.software.screen = configuration.screen
        display.metal.resolution = configuration.resolution
        let target = try OffscreenPresentationTarget(
            device: display.metal.device, width: configuration.targetWidth, height: configuration.targetHeight)
        var times: [Double] = []
        var total = 0.0
        // The first pass warms the caches and pipelines; only the repeats are counted.
        for pass in 0...configuration.repeats {
            var player = try DemoPlayer(assets: assets, demoNamed: configuration.demo, isTimedemo: true)
            var clock = HostClock()
            let start = ContinuousClock.now
            while player.ending == nil {
                let frameStart = ContinuousClock.now
                _ = clock.advance(by: 1 / 60, isTimedemo: true)
                guard let frame = try player.advance(delta: clock.frameDuration, observer: nil) else { continue }
                try display.show(frame, on: target)
                display.metal.waitUntilIdle()
                if pass > 0 { times.append(Self.milliseconds(ContinuousClock.now - frameStart)) }
            }
            if pass > 0 { total += Self.milliseconds(ContinuousClock.now - start) }
        }
        times.sort()
        func percentile(_ share: Double) -> Double {
            times.isEmpty ? 0 : times[min(times.count - 1, Int((Double(times.count) * share).rounded(.up)) - 1)]
        }
        let size =
            configuration.backend == .software
            ? "\(configuration.screen.width)x\(configuration.screen.height)"
            : "\(configuration.targetWidth)x\(configuration.targetHeight) \(configuration.resolution)"
        let fields = [
            configuration.demo, configuration.backend.rawValue, size, String(times.count / configuration.repeats),
            String(format: "%.1f", Double(times.count) / (total / 1000)),
            String(format: "%.3f", percentile(0.5)), String(format: "%.3f", percentile(0.95)),
            String(format: "%.3f", percentile(0.99)), String(format: "%.3f", times.last ?? 0),
        ]
        return fields.joined(separator: "\t") + "\n"
    }

    static let header = "demo\trenderer\tsize\tframes\tfps\tp50_ms\tp95_ms\tp99_ms\tmax_ms\n"

    private static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }
}
