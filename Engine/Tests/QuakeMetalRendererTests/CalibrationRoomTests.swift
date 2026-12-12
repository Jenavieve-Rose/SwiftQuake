// SPDX-License-Identifier: GPL-2.0-or-later
import Metal
import QuakeAssets
import QuakeClient
import QuakeMetalRenderer
import QuakeSoftwareRenderer
import QuakeTestSupport
import Testing
import simd

/// T7.1 and T7.2: an asymmetric room of flat panels, drawn by the GPU and ray cast on the CPU through
/// WinQuake's pixel centres. Every pixel must show the same panel, and depth must match `ClipSpace.depth`.
@Suite(
    "Calibration room", .tags(.retailData), .enabled(if: MetalTestSupport.isAvailable, "needs a GPU and Game Files/id1")
)
@MainActor
struct CalibrationRoomTests {
    /// A camera at the origin looking along +X, the whole 320 by 200 screen as the view.
    static let camera = Camera(origin: .zero, angles: .zero)

    /// Panels of different sizes, depths and sides, so a flipped axis, winding or depth range shows.
    static let room: [CalibrationPanel] = [
        panel(x: 64, y: 8...40, z: -8...24, facing: [-1, 0, 0], index: 10, number: 1),
        panel(x: 256, y: -300...300, z: -200...200, facing: [-1, 0, 0], index: 20, number: 2),
        floor(z: -48, x: 16...256, y: -300...300, index: 30, number: 3),
        panel(x: 128, y: -56 ... -28, z: 30...50, facing: [-1, 0, 0], index: 40, number: 4),
        panel(x: 160, y: -20...20, z: -16...16, facing: [1, 0, 0], index: 50, number: 5),
    ]

    @Test("T7.1: silhouettes and object IDs match the ray cast")
    func silhouettes() throws {
        let snapshot = try Self.draw(Self.room)
        let oracle = RoomOracle(panels: Self.room, camera: Self.camera, renderer: try Self.renderer())
        var mismatches = 0
        var ambiguous = 0
        for y in 0..<snapshot.height {
            for x in 0..<snapshot.width {
                guard let hit = oracle.hit(x: x, y: y) else {
                    ambiguous += 1
                    continue
                }
                let expectedObject = hit.panel.map { Self.room[$0].object } ?? .none
                let expectedIndex = hit.panel.map { Self.room[$0].index } ?? RendererSettings().clearColor
                if snapshot.object(x: x, y: y) != expectedObject || snapshot.index(x: x, y: y) != expectedIndex {
                    mismatches += 1
                }
            }
        }
        #expect(mismatches == 0)
        #expect(ambiguous < snapshot.width * snapshot.height / 1000)
        let objects = Set(snapshot.objects.map(ObjectID.init(rawValue:)))
        #expect(!objects.contains(Self.room[4].object), "the back-facing panel is culled")
        #expect(objects.isSuperset(of: Self.room.prefix(4).map(\.object)))
    }

    @Test("T7.2: depth samples are within 0.00001 of the expected depth")
    func depths() throws {
        let snapshot = try Self.draw(Self.room)
        let oracle = RoomOracle(panels: Self.room, camera: Self.camera, renderer: try Self.renderer())
        var worst: Float = 0
        var samples = 0
        for y in stride(from: 0, to: snapshot.height, by: 3) {
            for x in stride(from: 0, to: snapshot.width, by: 3) {
                guard let hit = oracle.hit(x: x, y: y), hit.panel != nil else { continue }
                worst = max(worst, abs(snapshot.depth(x: x, y: y) - ClipSpace.depth(atDistance: hit.distance)))
                samples += 1
            }
        }
        #expect(samples > 5000)
        #expect(worst <= 0.00001, "worst depth error \(worst)")
    }

    // MARK: Helpers

    private static var shared: MetalRenderer?

    static func renderer() throws -> MetalRenderer {
        if let shared { return shared }
        let renderer = try MetalRenderer(assets: try MetalTestSupport.assets())
        renderer.settings.viewSize = 120
        shared = renderer
        return renderer
    }

    static func draw(_ panels: [CalibrationPanel]) throws -> TargetSnapshot {
        let renderer = try renderer()
        let target = try OffscreenPresentationTarget(device: renderer.device, width: 320, height: 240)
        let palette = MetalTestSupport.paletteBytes(try MetalTestSupport.assets().palette)
        renderer.keepsTargets = true
        #expect(try renderer.renderCalibration(panels, camera: camera, palette: palette, to: target) == .rendered)
        return try renderer.readTargets()
    }

    /// A panel across x, its corners ordered so it faces `facing`.
    static func panel(
        x: Float, y: ClosedRange<Float>, z: ClosedRange<Float>, facing: SIMD3<Float>, index: UInt8, number: Int
    ) -> CalibrationPanel {
        oriented(
            [
                SIMD3(x, y.lowerBound, z.lowerBound), SIMD3(x, y.lowerBound, z.upperBound),
                SIMD3(x, y.upperBound, z.upperBound), SIMD3(x, y.upperBound, z.lowerBound),
            ],
            facing: facing, index: index, number: number)
    }

    /// A floor across z, facing up.
    static func floor(z: Float, x: ClosedRange<Float>, y: ClosedRange<Float>, index: UInt8, number: Int)
        -> CalibrationPanel
    {
        oriented(
            [
                SIMD3(x.lowerBound, y.lowerBound, z), SIMD3(x.upperBound, y.lowerBound, z),
                SIMD3(x.upperBound, y.upperBound, z), SIMD3(x.lowerBound, y.upperBound, z),
            ],
            facing: [0, 0, 1], index: index, number: number)
    }

    private static func oriented(_ corners: [SIMD3<Float>], facing: SIMD3<Float>, index: UInt8, number: Int)
        -> CalibrationPanel
    {
        let turn = dot(cross(corners[1] - corners[0], corners[2] - corners[0]), facing)
        let ordered = turn > 0 ? corners : corners.reversed()
        return CalibrationPanel(
            corners: [ordered[0], ordered[1], ordered[2], ordered[3]], index: index,
            object: ObjectID(.calibrationPanel, number))
    }
}

/// The CPU's answer for each pixel: the nearest front-facing panel the ray through WinQuake's pixel centre
/// hits, found with each panel grown and shrunk slightly so pixels on an edge are reported as ambiguous.
@MainActor
struct RoomOracle {
    struct Hit {
        let panel: Int?
        /// Distance along the view axis.
        let distance: Float
    }

    let panels: [CalibrationPanel]
    let camera: Camera
    let projection: ViewProjection
    let axes: AngleMath.Axes

    init(panels: [CalibrationPanel], camera: Camera, renderer: MetalRenderer) {
        self.panels = panels
        self.camera = camera
        projection = ViewProjection(
            viewSize: renderer.settings.viewSize, fieldOfView: camera.fieldOfView.x, intermission: false)
        axes = AngleMath.axes(of: camera.angles)
    }

    /// Nil when the pixel's centre lies so near an edge that rounding may pick either side.
    func hit(x: Int, y: Int) -> Hit? {
        let ray =
            axes.forward + axes.right * ((Float(x) - projection.xCenter) / projection.xScale)
            + axes.up * ((projection.yCenter - Float(y)) / projection.yScale)
        let grown = nearest(ray, margin: 0.002)
        let shrunk = nearest(ray, margin: -0.002)
        guard grown.panel == shrunk.panel else { return nil }
        return shrunk
    }

    private func nearest(_ ray: SIMD3<Float>, margin: Float) -> Hit {
        var best = Hit(panel: nil, distance: .infinity)
        for (number, panel) in panels.enumerated() {
            let corners = panel.corners
            let normal = cross(corners[1] - corners[0], corners[2] - corners[0])
            guard dot(normal, camera.origin - corners[0]) > 0 else { continue }
            let along = dot(normal, ray)
            guard along < 0 else { continue }
            let scale = dot(normal, corners[0] - camera.origin) / along
            let point = camera.origin + ray * scale
            var low = simd_min(simd_min(corners[0], corners[1]), simd_min(corners[2], corners[3]))
            var high = simd_max(simd_max(corners[0], corners[1]), simd_max(corners[2], corners[3]))
            // Grow or shrink within the panel's plane; across it, only allow for rounding.
            let slack = SIMD3<Float>((0..<3).map { high[$0] > low[$0] ? margin : 0.01 })
            low -= slack
            high += slack
            guard all(point .>= low), all(point .<= high) else { continue }
            let distance = dot(point - camera.origin, axes.forward)
            if distance < best.distance { best = Hit(panel: number, distance: distance) }
        }
        return best
    }
}
