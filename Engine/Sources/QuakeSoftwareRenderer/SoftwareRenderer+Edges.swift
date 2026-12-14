// SPDX-License-Identifier: GPL-2.0-or-later
// Edge emission and clipping follow id Software's WinQuake r_draw.c (R_EmitEdge, R_ClipEdge,
// R_EmitCachedEdge). Constants come from r_local.h (NEAR_CLIP).
import QuakeFoundation

/// The globals R_EmitEdge and R_ClipEdge share between the edges of one face.
///
/// The renderer keeps one of these. ``SoftwareRenderer/renderFace(_:clipFlags:)`` and
/// ``SoftwareRenderer/renderBrushModelFace(_:firstEdge:clipFlags:)`` reset the per-face fields before each
/// face, then feed the face's edges through ``SoftwareRenderer/clipEdge(_:_:planes:)``. The edges are
/// clipped against the frustum and projected, and the state carries what one edge leaves for the next: the
/// last projected vertex, the nearest depth, and where the outline crossed the left and right planes, so
/// that the outline can be closed along them afterwards.
///
/// ```swift
/// emitter.leftClipped = false
/// emitter.rightClipped = false
/// clipEdge(start, end, planes: clipFlags)
/// makesLeftEdge = makesLeftEdge || emitter.leftClipped
/// ```
struct EdgeEmitterState: Sendable {
    /// A Boolean value that indicates whether the last projected vertex can start the next edge.
    ///
    /// When edges chain end to start, the next edge reuses the stored vertex (`r_u1`…) instead of
    /// projecting it again.
    var lastVertexValid = false

    /// The screen column of the last projected vertex, in pixels.
    var lastU: Float = 0

    /// The screen row of the last projected vertex, in pixels.
    var lastV: Float = 0

    /// The inverse of the last projected vertex's depth.
    var lastInverseDepth: Float = 0

    /// The last projected vertex's row rounded up to a whole row.
    var lastCeilingV: Int32 = 0

    /// The nearest inverse depth on the face, for its mip level (`r_nearzi`).
    var nearInverseDepth: Float = 0

    /// A Boolean value that indicates whether edges only track depth and emit nothing.
    ///
    /// It is set for the right-edge closing pass.
    var tracksDepthOnly = false

    /// A Boolean value that indicates whether any edge of the current face has reached the scan.
    ///
    /// A face whose edges are all off screen or horizontal adds no surface.
    var emitted = false

    /// The cache entry the map edge being clipped will get (`cacheoffset`).
    var cacheEntry = EdgeCacheEntry.uncacheable

    /// The map edge being emitted, if it belongs to the world map (`r_pedge`).
    var owner: Int?

    /// A Boolean value that indicates whether the current edge was cut by the left frustum plane.
    var leftClipped = false

    /// A Boolean value that indicates whether the current edge was cut by the right frustum plane.
    var rightClipped = false

    /// Where the outline last came in through the left plane, in world units.
    var leftEnter = SIMD3<Float>.zero

    /// Where the outline last went out through the left plane, in world units.
    var leftExit = SIMD3<Float>.zero

    /// Where the outline last came in through the right plane, in world units.
    var rightEnter = SIMD3<Float>.zero

    /// Where the outline last went out through the right plane, in world units.
    var rightExit = SIMD3<Float>.zero
}

/// Clip-plane numbers whose crossings close a face's outline (`leftedge`, `rightedge`).
///
/// The numbers index the frustum's clip planes, which ``SoftwareRenderer/clipEdge(_:_:planes:)`` tests in
/// order from the lowest bit, so a mask of planes has bit ``left`` for the left plane and bit ``right`` for
/// the right.
///
/// ```swift
/// if index == ClipSide.left { emitter.leftClipped = true }
/// ```
enum ClipSide {
    /// The index of the left frustum plane.
    static let left = 0

    /// The index of the right frustum plane.
    static let right = 1

    /// A mask with the bit of each of the four frustum planes set.
    static let all: UInt8 = 0b1111
}

extension SoftwareRenderer {
    /// Faces closer than this are clamped to it (`NEAR_CLIP`).
    static let nearClip = 0.01

    /// Clips an edge against each frustum plane in `planes`, then emits what is left.
    ///
    /// This is WinQuake's `R_ClipEdge`. Planes are taken lowest bit first. An edge that crosses a plane is
    /// cut there and the rest is clipped against the remaining planes; an edge wholly outside is dropped.
    /// The crossings of the left and right planes are saved in ``EdgeEmitterState`` so the outline can be
    /// closed along them, and the edge's cache entry is marked `uncacheable` when it was cut.
    ///
    /// ```swift
    /// clipEdge(brush.map.vertices[first], brush.map.vertices[second], planes: clipFlags)
    /// ```
    ///
    /// - Parameters:
    ///   - start: The edge's first end, in world units.
    ///   - end: The edge's second end, in world units.
    ///   - planes: A mask of the frustum planes to clip against, one bit per plane; 0 emits the edge as it
    ///     is.
    func clipEdge(_ start: SIMD3<Float>, _ end: SIMD3<Float>, planes: UInt8) {
        var remaining = planes
        while remaining != 0 {
            let index = remaining.trailingZeroBitCount
            remaining &= remaining &- 1
            let plane = view.clipPlanes[index]
            let startDistance = CMath.dot(start, plane.normal) - plane.distance
            let endDistance = CMath.dot(end, plane.normal) - plane.distance
            if startDistance >= 0 {
                if endDistance >= 0 { continue }
                emitter.cacheEntry = .uncacheable
                let crossing = Self.crossing(start, end, startDistance, endDistance)
                if index == ClipSide.left {
                    emitter.leftClipped = true
                    emitter.leftExit = crossing
                } else if index == ClipSide.right {
                    emitter.rightClipped = true
                    emitter.rightExit = crossing
                }
                clipEdge(start, crossing, planes: remaining)
                return
            }
            if endDistance < 0 {
                if !emitter.leftClipped { emitter.cacheEntry = .fullyClipped(frame: frameCount) }
                return
            }
            emitter.lastVertexValid = false
            emitter.cacheEntry = .uncacheable
            let crossing = Self.crossing(start, end, startDistance, endDistance)
            if index == ClipSide.left {
                emitter.leftClipped = true
                emitter.leftEnter = crossing
            } else if index == ClipSide.right {
                emitter.rightClipped = true
                emitter.rightEnter = crossing
            }
            clipEdge(crossing, end, planes: remaining)
            return
        }
        emitEdge(start, end)
    }

    /// Returns the point where an edge crosses a plane.
    ///
    /// The point is found by interpolating from `start` by the fraction of the edge that lies on the first
    /// end's side, so the two distances must have opposite signs.
    ///
    /// - Parameters:
    ///   - start: The edge's first end.
    ///   - end: The edge's second end.
    ///   - startDistance: The signed distance of `start` from the plane.
    ///   - endDistance: The signed distance of `end` from the plane.
    /// - Returns: The crossing point, in the space of `start` and `end`.
    @inline(__always)
    private static func crossing(
        _ start: SIMD3<Float>, _ end: SIMD3<Float>, _ startDistance: Float, _ endDistance: Float
    ) -> SIMD3<Float> {
        let fraction = startDistance / (startDistance - endDistance)
        return SIMD3(
            start.x + fraction * (end.x - start.x), start.y + fraction * (end.y - start.y),
            start.z + fraction * (end.z - start.z))
    }

    /// Returns a world point projected to the screen, clamped to the view's limits, with its inverse depth.
    ///
    /// The point is moved into the view's frame and its depth is held at ``nearClip`` or more. The column and
    /// row are clamped to the projection's limits, which lie half a pixel outside the view.
    ///
    /// - Parameter point: A position in world units.
    /// - Returns: The screen column `u` and row `v` in pixels, and `inverseDepth`, the reciprocal of the
    ///   point's depth.
    @inline(__always)
    func projectVertex(_ point: SIMD3<Float>) -> (u: Float, v: Float, inverseDepth: Float) {
        var transformed = view.transform(point - view.modelOrigin)
        if Double(transformed.z) < Self.nearClip { transformed.z = Float(Self.nearClip) }
        let inverseDepth = Float(1.0 / Double(transformed.z))
        var u = projection.xCenter + projection.xScale * inverseDepth * transformed.x
        u = u.clamped(low: projection.leftLimit, high: projection.rightLimit)
        var v = projection.yCenter - projection.yScale * inverseDepth * transformed.y
        v = v.clamped(low: projection.topLimit, high: projection.bottomLimit)
        return (u, v, inverseDepth)
    }

    /// Projects an edge and files it under the row it starts on, sorted by column.
    ///
    /// This is WinQuake's `R_EmitEdge`. An edge that stays on one pixel row adds nothing to the scan, and an
    /// edge whose face only tracks depth updates ``EdgeEmitterState/nearInverseDepth`` and goes no further.
    ///
    /// - Parameters:
    ///   - start: The edge's first end, in world units, already clipped to the frustum.
    ///   - end: The edge's second end, in world units, already clipped to the frustum.
    func emitEdge(_ start: SIMD3<Float>, _ end: SIMD3<Float>) {
        var u0: Float
        var v0: Float
        var inverseDepth0: Float
        var ceilingV0: Int32
        if emitter.lastVertexValid {
            (u0, v0, inverseDepth0, ceilingV0) =
                (emitter.lastU, emitter.lastV, emitter.lastInverseDepth, emitter.lastCeilingV)
        } else {
            (u0, v0, inverseDepth0) = projectVertex(start)
            ceilingV0 = CMath.ceiling(v0)
        }
        let projected = projectVertex(end)
        (emitter.lastU, emitter.lastV, emitter.lastInverseDepth) = projected
        if projected.inverseDepth > inverseDepth0 { inverseDepth0 = projected.inverseDepth }
        if inverseDepth0 > emitter.nearInverseDepth { emitter.nearInverseDepth = inverseDepth0 }
        if emitter.tracksDepthOnly { return }
        emitter.emitted = true
        let ceilingV1 = CMath.ceiling(projected.v)
        emitter.lastCeilingV = ceilingV1
        if ceilingV0 == ceilingV1 {
            if case .uncacheable = emitter.cacheEntry {} else { emitter.cacheEntry = .fullyClipped(frame: frameCount) }
            return
        }
        let (edge, firstRow, lastRow) = scanEdge(
            from: SIMD2(u0, v0), ceiling: ceilingV0, to: SIMD2(projected.u, projected.v), ceiling: ceilingV1,
            nearInverseDepth: inverseDepth0)
        let sortU = edge.trailingSurface != 0 ? edge.u &+ 1 : edge.u
        scan.file(edge, firstRow: Int(firstRow), lastRow: Int(lastRow), sortU: sortU)
    }

    /// Makes the scan edge for a projected edge, with the rows it covers.
    ///
    /// The rows run from the higher end's rounded-up row to the row above the lower end's. The edge's column
    /// at the first row's centre, and its step per row, are in 12.20 fixed point. A downward edge trails the
    /// current surface and an upward edge leads it.
    ///
    /// - Parameters:
    ///   - start: The first end's screen column in `x` and row in `y`, in pixels.
    ///   - ceilingV0: The first end's row rounded up.
    ///   - end: The second end's screen column in `x` and row in `y`, in pixels.
    ///   - ceilingV1: The second end's row rounded up.
    ///   - nearInverseDepth: The larger inverse depth of the two ends.
    /// - Returns: The scan edge, and the first and last rows it covers.
    private func scanEdge(
        from start: SIMD2<Float>, ceiling ceilingV0: Int32, to end: SIMD2<Float>, ceiling ceilingV1: Int32,
        nearInverseDepth: Float
    ) -> (edge: ScanEdge, firstRow: Int32, lastRow: Int32) {
        var edge = ScanEdge()
        edge.owner = emitter.owner
        edge.nearInverseDepth = nearInverseDepth
        let firstRow: Int32
        let lastRow: Int32
        let uStep: Float
        let u: Float
        if ceilingV0 <= ceilingV1 {
            firstRow = ceilingV0
            lastRow = ceilingV1 - 1
            edge.trailingSurface = scan.surfaceCount
            uStep = (end.x - start.x) / (end.y - start.y)
            u = start.x + (Float(firstRow) - start.y) * uStep
        } else {
            lastRow = ceilingV0 - 1
            firstRow = ceilingV1
            edge.leadingSurface = scan.surfaceCount
            uStep = (start.x - end.x) / (start.y - end.y)
            u = end.x + (Float(firstRow) - end.y) * uStep
        }
        edge.uStep = Int32(saturating: uStep * Float(Self.fixed20One))
        edge.u = Int32(saturating: u * Float(Self.fixed20One) + Float(Self.fixed20Fraction))
        edge.u = edge.u.clamped(low: projection.leftLimitFixed, high: projection.rightLimitFixed)
        return (edge, firstRow, lastRow)
    }

    /// One in 12.20 fixed point.
    static let fixed20One: Int32 = 0x10_0000

    /// The largest fraction in 12.20 fixed point, added to a column to round it up.
    static let fixed20Fraction: Int32 = 0xF_FFFF

    /// Makes a map edge that was already emitted this frame also bound the current surface.
    ///
    /// This is WinQuake's `R_EmitCachedEdge`. The edge isn't projected again; it is marked as the other
    /// surface's boundary too, and its nearest depth is folded into the face's.
    ///
    /// - Parameter index: The index of the scan edge that was emitted for the map edge.
    func emitCachedEdge(_ index: Int) {
        let nearInverseDepth = scan.reuseEdge(index)
        if nearInverseDepth > emitter.nearInverseDepth { emitter.nearInverseDepth = nearInverseDepth }
        emitter.emitted = true
    }
}
