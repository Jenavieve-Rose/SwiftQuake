// SPDX-License-Identifier: GPL-2.0-or-later
// Edge emission and clipping follow id Software's WinQuake r_draw.c (R_EmitEdge, R_ClipEdge,
// R_EmitCachedEdge). Constants come from r_local.h (NEAR_CLIP).
import QuakeFoundation

/// The globals R_EmitEdge and R_ClipEdge share between the edges of one face.
struct EdgeEmitterState: Sendable {
    /// The last projected vertex, reused as the next edge's first when the edges chain (`r_u1`…).
    var lastVertexValid = false
    var lastU: Float = 0
    var lastV: Float = 0
    var lastInverseDepth: Float = 0
    var lastCeilingV: Int32 = 0
    /// The nearest inverse depth on the face, for its mip level (`r_nearzi`).
    var nearInverseDepth: Float = 0
    /// Only track depth, emit nothing (the right-edge closing pass).
    var tracksDepthOnly = false
    var emitted = false
    /// The cache entry the map edge being clipped will get (`cacheoffset`).
    var cacheEntry = EdgeCacheEntry.uncacheable
    /// The map edge being emitted, if it belongs to the world map (`r_pedge`).
    var owner: Int?
    var leftClipped = false
    var rightClipped = false
    var leftEnter = SIMD3<Float>.zero
    var leftExit = SIMD3<Float>.zero
    var rightEnter = SIMD3<Float>.zero
    var rightExit = SIMD3<Float>.zero
}

/// Clip-plane numbers whose crossings close a face's outline (`leftedge`, `rightedge`).
enum ClipSide {
    static let left = 0
    static let right = 1
    static let all: UInt8 = 0b1111
}

extension SoftwareRenderer {
    /// Faces closer than this are clamped to it (`NEAR_CLIP`).
    static let nearClip = 0.01

    /// R_ClipEdge: clips an edge against each plane in `planes` (lowest bit first), then emits what is left.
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

    @inline(__always)
    private static func crossing(
        _ start: SIMD3<Float>, _ end: SIMD3<Float>, _ startDistance: Float, _ endDistance: Float
    ) -> SIMD3<Float> {
        let fraction = startDistance / (startDistance - endDistance)
        return SIMD3(
            start.x + fraction * (end.x - start.x), start.y + fraction * (end.y - start.y),
            start.z + fraction * (end.z - start.z))
    }

    /// A world point projected to the screen, clamped half a pixel outside the view, with its inverse depth.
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

    /// R_EmitEdge: projects an edge and files it under the row it starts on, sorted by column.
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
        let index = edgeCount
        edgeCount += 1
        let (edge, firstRow, lastRow) = scanEdge(
            from: SIMD2(u0, v0), ceiling: ceilingV0, to: SIMD2(projected.u, projected.v), ceiling: ceilingV1,
            nearInverseDepth: inverseDepth0)
        let sortU = edge.trailingSurface != 0 ? edge.u &+ 1 : edge.u
        insertNewEdge(index, edge: edge, row: Int(firstRow), sortU: sortU)
        edges[index].nextRemoval = removeEdges[Int(lastRow)]
        removeEdges[Int(lastRow)] = index
    }

    // The edge's rows, from the higher end's rounded-up row to the row above the lower end's, and its column
    // at the first row's centre and per row in 12.20 fixed point. A downward edge trails the current surface.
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
            edge.trailingSurface = surfaceCount
            uStep = (end.x - start.x) / (end.y - start.y)
            u = start.x + (Float(firstRow) - start.y) * uStep
        } else {
            lastRow = ceilingV0 - 1
            firstRow = ceilingV1
            edge.leadingSurface = surfaceCount
            uStep = (start.x - end.x) / (start.y - end.y)
            u = end.x + (Float(firstRow) - end.y) * uStep
        }
        edge.uStep = Int32(saturating: uStep * Float(Self.fixed20One))
        edge.u = Int32(saturating: u * Float(Self.fixed20One) + Float(Self.fixed20Fraction))
        edge.u = edge.u.clamped(low: projection.leftLimitFixed, high: projection.rightLimitFixed)
        return (edge, firstRow, lastRow)
    }

    /// One in 12.20 fixed point, and the fraction that rounds a column up.
    static let fixed20One: Int32 = 0x10_0000
    static let fixed20Fraction: Int32 = 0xF_FFFF

    // Trailing edges sort after leading edges at the same column. A row's chain ends at the sentinel node,
    // which never takes part in it.
    private func insertNewEdge(_ index: Int, edge: ScanEdge, row: Int, sortU: Int32) {
        edges[index] = edge
        guard let first = newEdges[row], edges[first].u < sortU else {
            edges[index].next = newEdges[row] ?? EdgeNode.sentinel
            newEdges[row] = index
            return
        }
        var check = first
        while edges[check].next != EdgeNode.sentinel, edges[edges[check].next].u < sortU {
            check = edges[check].next
        }
        edges[index].next = edges[check].next
        edges[check].next = index
    }

    /// R_EmitCachedEdge: a map edge already emitted this frame now also bounds the current surface.
    func emitCachedEdge(_ index: Int) {
        if edges[index].trailingSurface == 0 {
            edges[index].trailingSurface = surfaceCount
        } else {
            edges[index].leadingSurface = surfaceCount
        }
        if edges[index].nearInverseDepth > emitter.nearInverseDepth {
            emitter.nearInverseDepth = edges[index].nearInverseDepth
        }
        emitter.emitted = true
    }
}
