// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeFoundation
import Testing

@testable import QuakeServer

/// T6.1: hull traces through `room.bsp` match WinQuake's `SV_RecursiveHullCheck` exactly.
@Suite("Hull traces")
struct HullTraceTests {
    /// One row of `room.traces.tsv`, captured from the C reference by `Reference/capture.c`.
    struct PinnedTrace {
        let name: String
        let fraction: Float
        let end: SIMD3<Float>
        let normal: SIMD3<Float>
        let startSolid: Bool
        let allSolid: Bool
    }

    static let moves: [String: (start: SIMD3<Float>, end: SIMD3<Float>)] = [
        "floor": (SIMD3(0, 0, 64), SIMD3(0, 0, -32)),
        "step-front": (SIMD3(0, 0, 8), SIMD3(64, 0, 8)),
        "above-step": (SIMD3(0, 0, 24), SIMD3(64, 0, 24)),
        "step-top": (SIMD3(64, 0, 32), SIMD3(64, 0, 0)),
    ]

    static func fixture(_ name: String, _ type: String) throws -> URL {
        try #require(Bundle.module.url(forResource: name, withExtension: type, subdirectory: "Fixtures"))
    }

    static func room() throws -> BSPMap {
        try BSPMap(data: Data(contentsOf: fixture("room", "bsp")), file: "room.bsp")
    }

    static func pinnedTraces() throws -> [PinnedTrace] {
        let text = try String(contentsOf: fixture("room.traces", "tsv"), encoding: .utf8)
        return text.split(separator: "\n").dropFirst().map { line in
            let cells = line.split(separator: "\t").map(String.init)
            let numbers = cells[1...7].map { QuakeNumber.value(of: $0) }
            return PinnedTrace(
                name: cells[0], fraction: numbers[0], end: SIMD3(numbers[1], numbers[2], numbers[3]),
                normal: SIMD3(numbers[4], numbers[5], numbers[6]), startSolid: cells[8] == "1",
                allSolid: cells[9] == "1")
        }
    }

    @Test("Point-hull traces match the C reference bit for bit")
    func pointHullMatchesReference() throws {
        let hull = MapHulls(try Self.room()).hull(ofSubmodel: 0, forBoxSize: .zero)
        let pinned = try Self.pinnedTraces()
        #expect(pinned.count == Self.moves.count)
        for expected in pinned {
            let move = try #require(Self.moves[expected.name])
            let trace = hull.trace(from: move.start, to: move.end)
            #expect(trace.fraction == expected.fraction, "\(expected.name)")
            #expect(trace.endPosition == expected.end, "\(expected.name)")
            #expect(trace.planeNormal == expected.normal, "\(expected.name)")
            #expect(trace.startSolid == expected.startSolid, "\(expected.name)")
            #expect(trace.allSolid == expected.allSolid, "\(expected.name)")
        }
    }

    @Test("Hull selection follows the box width")
    func hullSelection() throws {
        let hulls = MapHulls(try Self.room())
        #expect(hulls.hull(ofSubmodel: 0, forBoxSize: SIMD3(2, 2, 2)).clipMinimum == .zero)
        #expect(hulls.hull(ofSubmodel: 0, forBoxSize: SIMD3(32, 32, 56)).clipMinimum == SIMD3(-16, -16, -24))
        #expect(hulls.hull(ofSubmodel: 0, forBoxSize: SIMD3(33, 33, 56)).clipMinimum == SIMD3(-32, -32, -24))
    }

    @Test("A box hull is solid inside and open outside")
    func boxHull() {
        let box = ClipHull.box(minimum: SIMD3(-8, -8, -8), maximum: SIMD3(8, 8, 8))
        #expect(box.contents(at: .zero) == .solid)
        #expect(box.contents(at: SIMD3(9, 0, 0)) == .empty)
        #expect(box.contents(at: SIMD3(0, -9, 0)) == .empty)
        let trace = box.trace(from: SIMD3(-32, 0, 0), to: SIMD3(32, 0, 0))
        #expect(trace.fraction < 0.5)
        #expect(trace.planeNormal == SIMD3(-1, 0, 0))
        #expect(!trace.startSolid && !trace.allSolid)
    }

    @Test("The iterative trace stops a box 1/32 short of the plane it hits (ledger L11)")
    func iterativeTrace() {
        let box = ClipHull.box(minimum: SIMD3(-8, -8, -8), maximum: SIMD3(8, 8, 8))
        let trace = box.iterativeTrace(from: SIMD3(-32, 0, 0), to: SIMD3(32, 0, 0))
        #expect(trace.fraction == Float((24 - 0.03125) / 64))
        #expect(trace.endPosition == SIMD3(-8.03125, 0, 0))
        #expect(trace.planeNormal == SIMD3(-1, 0, 0))
        #expect(trace.planeDistance == 8)
        #expect(!trace.startSolid && !trace.allSolid)
        let inside = box.iterativeTrace(from: .zero, to: .zero)
        #expect(inside.startSolid && inside.allSolid && inside.fraction == 1)
        let open = box.iterativeTrace(from: SIMD3(-32, 0, 0), to: SIMD3(-16, 0, 0))
        #expect(open.fraction == 1 && open.inOpen && !open.allSolid)
    }

    @Test("Point contents tell open space from solid")
    func pointContents() throws {
        let world = CollisionWorldProbe(map: try Self.room())
        #expect(world.contents(at: SIMD3(0, 0, 32)) == .empty)
        #expect(world.contents(at: SIMD3(0, 0, -64)) == .solid)
    }
}

/// Point queries need no entities, so tests reach them through the world's hulls directly.
private struct CollisionWorldProbe {
    let hull: ClipHull

    init(map: BSPMap) {
        hull = MapHulls(map).worldPointHull
    }

    func contents(at point: SIMD3<Float>) -> BSPContents { hull.contents(at: point) }
}
