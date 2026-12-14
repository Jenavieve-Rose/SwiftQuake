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

/// A timedemo run of one demo through one renderer, timed frame by frame.
///
/// `quaketool benchmark` makes one of these for each ``Configuration`` that
/// ``ToolCommand/benchmarkConfigurations(demo:repeats:softwareSizes:)`` lists, and joins the rows they
/// return under ``header`` into one tab-separated table.
///
/// The run follows WinQuake's `timedemo` (`CL_TimeDemo_f` and `CL_FinishTimeDemo` in `cl_demo.c`): the demo
/// plays one message for each host frame, as fast as the machine allows. Unlike WinQuake, which reports only
/// the mean rate, each frame here is timed on its own, so the percentiles show the slow frames a mean hides.
///
/// ```swift
/// var table = Benchmark.header
/// for configuration in ToolCommand.benchmarkConfigurations(demo: "demo1", repeats: 3) {
///     table += try Benchmark(configuration: configuration).run(assets: assets)
/// }
/// ```
@MainActor
struct Benchmark {
    /// The settings of one benchmark run: the demo, the renderer, and the sizes it draws at.
    ///
    /// Which fields matter depends on ``backend``. The software renderer draws at ``screen`` and ignores
    /// ``resolution``; the Metal renderer draws at ``resolution`` into the target and ignores ``screen``.
    /// Both show the finished picture on an off-screen target ``targetWidth`` by ``targetHeight`` pixels.
    ///
    /// ```swift
    /// let configuration = Benchmark.Configuration(
    ///     demo: "demo1", backend: .metal, screen: .classic, targetWidth: 1920, targetHeight: 1080,
    ///     resolution: .native, repeats: 3)
    /// ```
    struct Configuration: Sendable {
        /// The name of the demo to play, with or without its `.dem` extension, as the game files have it.
        var demo: String

        /// The renderer that draws the demo's frames.
        var backend: GameDisplay.Backend

        /// The software renderer's video mode.
        var screen: ScreenGeometry

        /// The width in pixels of the off-screen target that stands in for the window the picture is drawn
        /// into.
        var targetWidth: Int

        /// The height in pixels of the off-screen target that stands in for the window.
        var targetHeight: Int

        /// The number of pixels the Metal renderer draws the 3D view with.
        var resolution: RenderResolution

        /// The number of timed passes through the demo, after one untimed pass that warms the caches.
        ///
        /// The value must be at least 1: ``Benchmark/run(assets:)`` divides by it.
        var repeats: Int
    }

    /// The settings this run plays the demo with.
    let configuration: Configuration

    /// Plays the demo through the configured renderer and returns one row of the benchmark table.
    ///
    /// The demo plays ``Configuration/repeats`` + 1 times. The first pass warms the caches and the GPU's
    /// pipelines and isn't counted. In every later pass each frame is timed from the start of its host frame
    /// until the GPU has finished the picture, so a frame's time includes reading the demo and drawing it.
    ///
    /// The row's fields are separated by tabs, end with a newline and match ``header``:
    ///
    /// - The demo's name and the renderer's name.
    /// - The size: the software screen as `640x480`, or the Metal target and resolution as
    ///   `1920x1080 native`.
    /// - The number of frames in one pass.
    /// - The mean rate in frames a second, over the whole of the timed passes.
    /// - The 50th, 95th and 99th percentile frame times and the longest frame time, in milliseconds.
    ///
    /// ```swift
    /// let row = try Benchmark(configuration: configuration).run(assets: assets)
    /// // "demo1\tmetal\t1920x1080 native\t…\n"
    /// ```
    ///
    /// - Parameter assets: The game's files, which hold the demo and everything the renderers load.
    /// - Returns: The row, as tab-separated text that ends with a newline.
    /// - Throws: An error from the renderers when the display or the off-screen target can't be made or a
    ///   frame can't be shown, and an error from `DemoPlayer` when the demo is missing or malformed.
    /// - Precondition: ``Configuration/repeats`` is at least 1.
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

    /// The first line of the benchmark table: the name of each column of a row that ``run(assets:)`` returns.
    ///
    /// The columns are separated by tabs and the line ends with a newline, as the rows do.
    static let header = "demo\trenderer\tsize\tframes\tfps\tp50_ms\tp95_ms\tp99_ms\tmax_ms\n"

    /// Returns `duration` in milliseconds, with its fraction.
    ///
    /// - Parameter duration: The length of time to convert.
    /// - Returns: The whole seconds and the attoseconds of `duration`, each scaled to milliseconds and added.
    private static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }
}
