// SPDX-License-Identifier: GPL-2.0-or-later
// Traces follow id Software's WinQuake world.c (SV_RecursiveHullCheck). DIST_EPSILON and the 0.1
// backup step are double constants in C, so those sums are computed in double.
import QuakeAssets
import QuakeVM

/// The result of sweeping a box from one point toward another (`trace_t`).
public struct TraceResult: Sendable, Equatable {
    /// The whole move was inside solid.
    public var allSolid = true
    /// The move started inside solid.
    public var startSolid = false
    public var inOpen = false
    public var inWater = false
    /// How much of the move completed: 1 when nothing was hit.
    public var fraction: Float = 1
    /// Where the box stopped.
    public var endPosition: SIMD3<Float>
    /// The plane the box hit, facing the side the move came from.
    public var planeNormal = SIMD3<Float>.zero
    public var planeDistance: Float = 0
    /// The entity hit, or `nil` when nothing was.
    public var entity: EntityID?

    public init(endPosition: SIMD3<Float>) {
        self.endPosition = endPosition
    }
}

extension ClipHull {
    /// `DIST_EPSILON`: a hit stops this far in front of the plane.
    static let surfaceEpsilon = 0.03125

    /// Sweeps a point from `start` to `end` through this hull, both in the hull's own coordinates.
    func trace(from start: SIMD3<Float>, to end: SIMD3<Float>) -> TraceResult {
        var result = TraceResult(endPosition: end)
        _ = check(root, startFraction: 0, endFraction: 1, start, end, &result)
        return result
    }

    /// `SV_RecursiveHullCheck`. Returns `false` once the trace has hit something.
    private func check(
        _ child: ClipChild, startFraction: Float, endFraction: Float, _ start: SIMD3<Float>,
        _ end: SIMD3<Float>, _ result: inout TraceResult
    ) -> Bool {
        // C calls itself for each node the whole move lies on one side of. Going round again instead keeps a deep
        // hull from using up a small thread stack.
        var child = child
        var node: HullNode
        var startDistance: Float
        var endDistance: Float
        while true {
            switch child {
            case .contents(let contents):
                Self.recordLeaf(contents, in: &result)
                return true
            case .node(let index):
                node = nodes[index]
            }
            startDistance = node.plane.signedDistance(to: start)
            endDistance = node.plane.signedDistance(to: end)
            if startDistance >= 0 && endDistance >= 0 {
                child = node.front
            } else if startDistance < 0 && endDistance < 0 {
                child = node.back
            } else {
                break
            }
        }
        let isBack = startDistance < 0
        let epsilon = isBack ? Self.surfaceEpsilon : -Self.surfaceEpsilon
        var fraction = Float((Double(startDistance) + epsilon) / Double(startDistance - endDistance))
        fraction = min(max(fraction, 0), 1)
        var middleFraction = startFraction + (endFraction - startFraction) * fraction
        var middle = start + fraction * (end - start)
        let near = node.child(onBackSide: isBack)
        let far = node.child(onBackSide: !isBack)
        guard check(near, startFraction: startFraction, endFraction: middleFraction, start, middle, &result) else {
            return false
        }
        if contents(at: middle, from: far) != .solid {
            return check(far, startFraction: middleFraction, endFraction: endFraction, middle, end, &result)
        }
        if result.allSolid { return false }  // Never got out of the solid area.
        // C negates by subtracting from the origin, so a zero component stays +0.
        result.planeNormal = isBack ? SIMD3<Float>.zero - node.plane.normal : node.plane.normal
        result.planeDistance = isBack ? -node.plane.distance : node.plane.distance
        // Floating point error can leave the midpoint in solid: back up until it is not.
        while contents(at: middle) == .solid {
            fraction = Float(Double(fraction) - 0.1)
            if fraction < 0 { break }  // "backup past 0"
            middleFraction = startFraction + (endFraction - startFraction) * fraction
            middle = start + fraction * (end - start)
        }
        result.fraction = middleFraction
        result.endPosition = middle
        return false
    }

    private static func recordLeaf(_ contents: BSPContents, in result: inout TraceResult) {
        guard contents != .solid else {
            result.startSolid = true
            return
        }
        result.allSolid = false
        if contents == .empty {
            result.inOpen = true
        } else {
            result.inWater = true
        }
    }
}
