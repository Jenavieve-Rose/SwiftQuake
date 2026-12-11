// SPDX-License-Identifier: GPL-2.0-or-later
// The extended profile's trace follows vkQuake 1.37's world.c (SV_RecursiveHullCheck with
// sv_fte_recursivehullckeck 1, Q1BSP_RecursiveHullTrace, FTE's trace) and mathlib.h
// (DoublePrecisionDotProduct). DIST_EPSILON is a double constant in C, so those sums are computed in double.
import QuakeAssets

extension ClipHull {
    /// What `Q1BSP_RecursiveHullTrace` reports for one part of a sweep.
    private enum Reach {
        case empty
        case solid
        case impact
    }

    /// vkQuake's sweep (ledger L11): FTE's trace, which splits a move at the actual crossing points and
    /// measures the final impact against the whole move. Solid and clip contents stop it (`CONTENTMASK_ANYSOLID`).
    func iterativeTrace(from start: SIMD3<Float>, to end: SIMD3<Float>) -> TraceResult {
        var result = TraceResult(endPosition: end)
        if start == end {
            // A point cannot cross a plane.
            Self.recordIterativeLeaf(contents(at: start, from: root), in: &result)
            return result
        }
        _ = iterate(root, startFraction: 0, endFraction: 1, start, end, whole: (start, end), &result)
        return result
    }

    private static func stops(_ contents: BSPContents) -> Bool { contents == .solid || contents == .clip }

    /// The leaf branch of `Q1BSP_RecursiveHullTrace`, also the point test of `SV_RecursiveHullCheck`.
    @discardableResult
    private static func recordIterativeLeaf(_ contents: BSPContents, in result: inout TraceResult) -> Reach {
        if stops(contents) {
            if result.allSolid { result.startSolid = true }
            return .solid
        }
        result.allSolid = false
        if contents == .empty {
            result.inOpen = true
        } else if contents != .solid {
            result.inWater = true
        }
        return .empty
    }

    /// `Q1BSP_RecursiveHullTrace`.
    private func iterate(
        _ child: ClipChild, startFraction: Float, endFraction: Float, _ start: SIMD3<Float>, _ end: SIMD3<Float>,
        whole: (start: SIMD3<Float>, end: SIMD3<Float>), _ result: inout TraceResult
    ) -> Reach {
        var child = child
        var node: HullNode
        while true {
            switch child {
            case .contents(let contents):
                return Self.recordIterativeLeaf(contents, in: &result)
            case .node(let index):
                node = nodes[index]
            }
            let startDistance = node.plane.doubleDistance(to: start)
            let endDistance = node.plane.doubleDistance(to: end)
            if startDistance >= 0 && endDistance >= 0 {
                child = node.front
            } else if startDistance < 0 && endDistance < 0 {
                child = node.back
            } else {
                break
            }
        }
        // Where the whole move crosses the plane, in single precision.
        let wholeStart = node.plane.signedDistanceInFloat(to: whole.start)
        let wholeEnd = node.plane.signedDistanceInFloat(to: whole.end)
        let isBack = wholeStart < 0
        var crossing = wholeStart / (wholeStart - wholeEnd)
        if crossing < startFraction { crossing = startFraction }
        if crossing > endFraction { crossing = endFraction }
        let middle = Self.interpolate(whole.start, crossing, whole.end)
        let near = iterate(
            node.child(onBackSide: isBack), startFraction: startFraction, endFraction: crossing, start, middle,
            whole: whole, &result)
        if near != .empty && !result.allSolid { return near }
        let far = iterate(
            node.child(onBackSide: !isBack), startFraction: crossing, endFraction: endFraction, middle, end,
            whole: whole, &result)
        if far != .solid { return far }
        // Impact: the plane faces the side the move came from (VectorNegate, so a zero component becomes -0).
        let normal = isBack ? -node.plane.normal : node.plane.normal
        let distance = isBack ? -node.plane.distance : node.plane.distance
        result.planeNormal = normal
        result.planeDistance = distance
        let impactStart = Self.doubleDistance(normal, distance, whole.start)
        let impactEnd = Self.doubleDistance(normal, distance, whole.end)
        var fraction = Float((Double(impactStart) - Self.surfaceEpsilon) / Double(impactStart - impactEnd))
        fraction = min(max(fraction, 0), 1)  // CLAMP (0, midf, 1)
        result.fraction = fraction
        result.endPosition = Self.interpolate(whole.start, fraction, whole.end)
        return .impact
    }

    /// `VectorInterpolate`: `a + (b - a) * t`, in single precision.
    private static func interpolate(_ a: SIMD3<Float>, _ t: Float, _ b: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t)
    }

    /// `DoublePrecisionDotProduct (normal, point) - dist`, rounded once to float.
    private static func doubleDistance(_ normal: SIMD3<Float>, _ distance: Float, _ point: SIMD3<Float>) -> Float {
        let dot =
            Double(normal.x) * Double(point.x) + Double(normal.y) * Double(point.y)
            + Double(normal.z) * Double(point.z)
        return Float(dot - Double(distance))
    }
}

extension HullPlane {
    /// vkQuake's node test: one coordinate for an axial plane, otherwise a double dot product.
    func doubleDistance(to point: SIMD3<Float>) -> Float {
        if let axis { return point[axis] - distance }
        let dot =
            Double(normal.x) * Double(point.x) + Double(normal.y) * Double(point.y)
            + Double(normal.z) * Double(point.z)
        return Float(dot - Double(distance))
    }

    /// vkQuake's crossing test against the whole move: one coordinate, otherwise `DotProduct` in single precision.
    func signedDistanceInFloat(to point: SIMD3<Float>) -> Float {
        if let axis { return point[axis] - distance }
        return normal.x * point.x + normal.y * point.y + normal.z * point.z - distance
    }
}
