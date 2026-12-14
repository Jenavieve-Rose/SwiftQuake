// SPDX-License-Identifier: GPL-2.0-or-later
// Traces follow id Software's WinQuake world.c (SV_RecursiveHullCheck). DIST_EPSILON and the 0.1
// backup step are double constants in C, so those sums are computed in double.
import QuakeAssets
import QuakeVM

/// The result of sweeping a box from one point toward another (`trace_t`).
///
/// A trace through one hull fills in everything but ``entity``, and ``CollisionWorld`` sets ``entity``
/// when it combines the traces of several entities. The plane fields are only valid when ``fraction`` is
/// less than 1 and ``allSolid`` is `false`. QuakeC sees the same values in its `trace_*` globals after
/// `traceline`.
///
/// The classic profile makes results with ``ClipHull/trace(from:to:)``, WinQuake's trace. The extended
/// profile makes them with ``ClipHull/iterativeTrace(from:to:)``, vkQuake's (ledger L11), which counts a
/// leaf with clip contents as solid.
///
/// ```swift
/// let trace = hull.trace(from: origin, to: origin + velocity * frameTime)
/// if trace.fraction < 1 { velocity = .zero }
/// ```
public struct TraceResult: Sendable, Equatable {
    /// A Boolean value that indicates whether the whole move was inside solid.
    ///
    /// The plane isn't valid when this is `true`. A new result starts as `true` and becomes `false` as
    /// soon as the trace passes through a leaf that isn't solid.
    public var allSolid = true

    /// A Boolean value that indicates whether the move started inside solid.
    public var startSolid = false

    /// A Boolean value that indicates whether the move passed through empty space.
    public var inOpen = false

    /// A Boolean value that indicates whether the move passed through a leaf that is neither solid nor
    /// empty, such as water, slime or lava.
    public var inWater = false

    /// How much of the move completed, from 0 to 1: 1 when nothing was hit.
    public var fraction: Float = 1

    /// Where the box stopped, in the same space as the move's start and end.
    public var endPosition: SIMD3<Float>

    /// The normal of the plane the box hit, facing the side the move came from.
    ///
    /// It is zero when nothing was hit.
    public var planeNormal = SIMD3<Float>.zero

    /// The distance of the plane the box hit from the origin, along ``planeNormal``.
    public var planeDistance: Float = 0

    /// The entity hit, or `nil` when nothing was.
    public var entity: EntityID?

    /// Creates a result for a move that hits nothing.
    ///
    /// The result has a ``fraction`` of 1, no plane, and starts out ``allSolid``.
    ///
    /// - Parameter endPosition: Where the move ends if nothing is in the way.
    public init(endPosition: SIMD3<Float>) {
        self.endPosition = endPosition
    }
}

extension ClipHull {
    /// The distance in world units that a hit stops in front of the plane (`DIST_EPSILON`).
    ///
    /// It is a `Double`, as the constant is in C, so the sums that use it are computed in double
    /// precision.
    static let surfaceEpsilon = 0.03125

    /// Returns where a point moving from `start` to `end` first hits this hull.
    ///
    /// Both points are in the hull's own coordinates. The point stops ``surfaceEpsilon`` short of the
    /// surface it hits. The trace follows WinQuake's `SV_RecursiveHullCheck` (`world.c`).
    ///
    /// ``CollisionWorld`` uses this trace under the classic profile. Under the extended profile it uses
    /// ``iterativeTrace(from:to:)`` instead (ledger L11).
    ///
    /// ```swift
    /// let trace = hull.trace(from: start - offset, to: end - offset)
    /// ```
    ///
    /// - Parameters:
    ///   - start: The point the move begins at.
    ///   - end: The point the move ends at if nothing is in the way.
    /// - Returns: The trace: how far the point got as a fraction of the move, where it stopped, and the
    ///   plane it hit. Its ``TraceResult/entity`` is `nil`.
    func trace(from start: SIMD3<Float>, to end: SIMD3<Float>) -> TraceResult {
        var result = TraceResult(endPosition: end)
        _ = check(root, startFraction: 0, endFraction: 1, start, end, &result)
        return result
    }

    /// Walks one branch of the hull's tree along a segment of the move (`SV_RecursiveHullCheck`).
    ///
    /// At each node the segment is either wholly on one side of the plane, so the walk goes down that
    /// side, or it crosses the plane and is split in two. The near part is walked first. If the far part
    /// begins in solid, the move ends at the crossing point, which is backed off the surface and
    /// recorded in `result`.
    ///
    /// Going down one side is a loop here, where C calls itself for every node. Only a segment that is split
    /// calls this method again, so a deep hull doesn't use up a small thread stack.
    ///
    /// - Parameters:
    ///   - child: The node or leaf to walk.
    ///   - startFraction: The fraction of the whole move at which this segment begins.
    ///   - endFraction: The fraction of the whole move at which this segment ends.
    ///   - start: The segment's first point.
    ///   - end: The segment's last point.
    ///   - result: The trace being built, which is updated with each leaf and with the hit.
    /// - Returns: `true` while the move is unobstructed so far; `false` once the trace has hit something.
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

    /// Notes in `result` what a leaf the move passed through contains.
    ///
    /// Solid sets ``TraceResult/startSolid``. Any other contents clear ``TraceResult/allSolid``, and
    /// set ``TraceResult/inOpen`` for empty space or ``TraceResult/inWater`` for anything else.
    ///
    /// - Parameters:
    ///   - contents: What the leaf contains.
    ///   - result: The trace being built.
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
