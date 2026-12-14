// SPDX-License-Identifier: GPL-2.0-or-later
// The extended profile's trace follows vkQuake 1.37's world.c (SV_RecursiveHullCheck with
// sv_fte_recursivehullckeck 1, Q1BSP_RecursiveHullTrace, FTE's trace) and mathlib.h
// (DoublePrecisionDotProduct). DIST_EPSILON is a double constant in C, so those sums are computed in double.
import QuakeAssets

extension ClipHull {
    /// What `Q1BSP_RecursiveHullTrace` reports for one part of a sweep.
    ///
    /// ``iterate(_:startFraction:endFraction:_:_:whole:_:)`` returns one for each part of the move it visits, and
    /// uses the near part's value to decide whether the far part needs visiting.
    private enum Reach {
        /// The part of the move is in open space or a liquid.
        case empty

        /// The part of the move is inside a solid or clip leaf.
        case solid

        /// The move hit a surface in this part, and the result holds the impact.
        case impact
    }

    /// Returns the first point where a box moving along a line hits the hull, using vkQuake's sweep (ledger L11).
    ///
    /// This is FTE's trace, which splits a move at the actual crossing points and measures the final impact
    /// against the whole move. Solid and clip contents stop it (`CONTENTMASK_ANYSOLID`). The extended profile
    /// uses it in place of WinQuake's `SV_RecursiveHullCheck`.
    ///
    /// ```swift
    /// let trace = hull.iterativeTrace(from: origin, to: origin + velocity * frameTime)
    /// if trace.fraction < 1 { velocity = .zero }
    /// ```
    ///
    /// - Parameters:
    ///   - start: The box's origin before the move, in hull space.
    ///   - end: The box's origin after the move if nothing is in the way.
    /// - Returns: The trace: how far the move got as a fraction, where it stopped, the plane it hit, and what
    ///   the move passed through.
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

    /// Returns `true` if a leaf with these contents stops a move; otherwise, `false`.
    ///
    /// - Parameter contents: The leaf's contents.
    /// - Returns: Whether the contents are solid or clip.
    private static func stops(_ contents: BSPContents) -> Bool { contents == .solid || contents == .clip }

    /// Updates `result` for a leaf and reports what the leaf is.
    ///
    /// This is the leaf branch of `Q1BSP_RecursiveHullTrace`, and also the point test of
    /// `SV_RecursiveHullCheck`.
    ///
    /// - Parameters:
    ///   - contents: The leaf's contents.
    ///   - result: The trace to update: its solid, open and water flags.
    /// - Returns: ``Reach/solid`` for a leaf that stops the move; otherwise, ``Reach/empty``.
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

    /// Traces one part of a move down the clip tree, as `Q1BSP_RecursiveHullTrace` does.
    ///
    /// It walks down while both ends of the part are on the same side of a node's plane. At a node the part
    /// crosses, it splits the part where the whole move crosses the plane, visits the near side, and visits the
    /// far side only if the near side was empty. A far side that is solid gives the impact, measured against
    /// the whole move and backed off by ``ClipHull/surfaceEpsilon``.
    ///
    /// - Parameters:
    ///   - child: The tree position to start from.
    ///   - startFraction: How far along the whole move this part begins, from 0 to 1.
    ///   - endFraction: How far along the whole move this part ends, from 0 to 1.
    ///   - start: Where this part of the move begins.
    ///   - end: Where this part of the move ends.
    ///   - whole: The start and end of the entire move.
    ///   - result: The trace to fill in as the walk finds contents and an impact.
    /// - Returns: What this part of the move reached.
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

    /// Returns the point a fraction of the way from `a` to `b`, as `VectorInterpolate` does.
    ///
    /// The result is `a + (b - a) * t`, in single precision.
    ///
    /// - Parameters:
    ///   - a: The start point.
    ///   - t: The fraction of the way to `b`; 0 gives `a` and 1 gives `b`.
    ///   - b: The end point.
    /// - Returns: The interpolated point.
    private static func interpolate(_ a: SIMD3<Float>, _ t: Float, _ b: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t)
    }

    /// Returns how far a point is in front of a plane, computed in double precision.
    ///
    /// The value is `DoublePrecisionDotProduct (normal, point) - dist`, rounded once to float.
    ///
    /// - Parameters:
    ///   - normal: The plane's normal.
    ///   - distance: The plane's distance from the origin along `normal`.
    ///   - point: The point to measure.
    /// - Returns: The signed distance, positive in front of the plane.
    private static func doubleDistance(_ normal: SIMD3<Float>, _ distance: Float, _ point: SIMD3<Float>) -> Float {
        let dot =
            Double(normal.x) * Double(point.x) + Double(normal.y) * Double(point.y)
            + Double(normal.z) * Double(point.z)
        return Float(dot - Double(distance))
    }
}

extension HullPlane {
    /// Returns how far a point is in front of the plane, for choosing a side at a clip node.
    ///
    /// vkQuake's node test: one coordinate for an axial plane, otherwise a double dot product.
    ///
    /// - Parameter point: The point to measure.
    /// - Returns: The signed distance, positive in front of the plane.
    func doubleDistance(to point: SIMD3<Float>) -> Float {
        if let axis { return point[axis] - distance }
        let dot =
            Double(normal.x) * Double(point.x) + Double(normal.y) * Double(point.y)
            + Double(normal.z) * Double(point.z)
        return Float(dot - Double(distance))
    }

    /// Returns how far a point is in front of the plane, for finding where the whole move crosses it.
    ///
    /// vkQuake's crossing test against the whole move: one coordinate, otherwise `DotProduct` in single
    /// precision.
    ///
    /// - Parameter point: The point to measure.
    /// - Returns: The signed distance, positive in front of the plane.
    func signedDistanceInFloat(to point: SIMD3<Float>) -> Float {
        if let axis { return point[axis] - distance }
        return normal.x * point.x + normal.y * point.y + normal.z * point.z - distance
    }
}
