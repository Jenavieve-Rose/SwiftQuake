// SPDX-License-Identifier: GPL-2.0-or-later
// Turning one row's active edges into spans follows id Software's WinQuake r_edge.c (R_GenerateSpans,
// R_LeadingEdge, R_TrailingEdge, R_CleanupSpan).

extension ScanState {
    /// R_GenerateSpans: one row's edges, left to right, opening and closing surfaces.
    mutating func generateSpans() {
        let background = SurfaceSlot.background
        surfaces[background].next = background
        surfaces[background].previous = background
        surfaces[background].lastU = edges[EdgeNode.head].u >> 20
        var edge = edges[EdgeNode.head].next
        while edge != EdgeNode.tail {
            let trailing = edges[edge].trailingSurface
            if trailing != 0 {
                trailingEdge(surface: trailing, edge: edge)
                if edges[edge].leadingSurface == 0 {
                    edge = edges[edge].next
                    continue
                }
            }
            leadingEdge(edge)
            edge = edges[edge].next
        }
        cleanupSpan()
    }

    /// Records a span on a surface (`span_p++`).
    @inline(__always)
    mutating func addSpan(to surface: Int, from start: Int32, to end: Int32) {
        guard spanCount < ScanLimits.spanCapacity else {
            undrawnPixelCount += Int(end &- start)
            poolRefusalCount += 1
            return
        }
        if surface == SurfaceSlot.background { undrawnPixelCount += Int(end &- start) }
        spans[spanCount] = Span(u: start, v: currentRow, count: end &- start, next: surfaces[surface].spans)
        surfaces[surface].spans = spanCount
        spanCount += 1
    }

    /// R_TrailingEdge: a surface ends here; if it was in front, its span closes and the next one's starts.
    private mutating func trailingEdge(surface: Int, edge: Int) {
        surfaces[surface].spanState -= 1
        guard surfaces[surface].spanState == 0 else { return }
        if surface == surfaces[SurfaceSlot.background].next {
            let column = edges[edge].u >> 20
            if column > surfaces[surface].lastU { addSpan(to: surface, from: surfaces[surface].lastU, to: column) }
            surfaces[surfaces[surface].next].lastU = column
        }
        surfaces[surfaces[surface].previous].next = surfaces[surface].next
        surfaces[surfaces[surface].next].previous = surfaces[surface].previous
    }

    /// R_LeadingEdge: a surface starts here; it is inserted by key, and if it lands in front the span of
    /// the surface it covers closes.
    private mutating func leadingEdge(_ edge: Int) {
        let surface = edges[edge].leadingSurface
        guard surface != 0 else { return }
        surfaces[surface].spanState += 1
        guard surfaces[surface].spanState == 1 else { return }
        let key = surfaces[surface].key
        var other = surfaces[SurfaceSlot.background].next
        var isNewTop = key < surfaces[other].key
        if !isNewTop, surfaces[surface].isInSubmodel, key == surfaces[other].key {
            isNewTop = submodelSortsInFront(surface, of: other, at: edge)
        }
        if !isNewTop {
            search: while true {
                repeat { other = surfaces[other].next } while key > surfaces[other].key
                guard key == surfaces[other].key else { break search }
                if surfaces[surface].isInSubmodel, submodelSortsInFront(surface, of: other, at: edge) {
                    break search
                }
            }
        }
        if isNewTop {
            let column = edges[edge].u >> 20
            if closesSeam(before: column, behind: other) {
                surfaces[surface].lastU = surfaces[other].lastU
            } else {
                if column > surfaces[other].lastU { addSpan(to: other, from: surfaces[other].lastU, to: column) }
                surfaces[surface].lastU = column
            }
        }
        surfaces[surface].next = other
        surfaces[surface].previous = surfaces[other].previous
        surfaces[surfaces[other].previous].next = surface
        surfaces[other].previous = surface
    }

    // Under the extended profile, a single background pixel between a surface that ended and one that starts is a
    // seam, not a view past the world's edge: the new surface takes it. Background at the view's left edge stays.
    private func closesSeam(before column: Int32, behind other: Int) -> Bool {
        guard closesSeams, other == SurfaceSlot.background else { return false }
        let start = surfaces[other].lastU
        return column &- start == 1 && start > edges[EdgeNode.head].u >> 20
    }

    // Brush entities in one leaf share a key, so their order comes from depth at the edge: in front if
    // nearer by more than 1%, or within 1% and getting nearer faster to the right.
    private func submodelSortsInFront(_ surface: Int, of other: Int, at edge: Int) -> Bool {
        let column =
            Double(Float(edges[edge].u &- SoftwareRenderer.fixed20Fraction))
            * (1.0 / Double(SoftwareRenderer.fixed20One))
        let newDepth = inverseDepth(of: surfaces[surface], column: column)
        let testDepth = inverseDepth(of: surfaces[other], column: column)
        if newDepth * 0.99 >= testDepth { return true }
        return newDepth * 1.01 >= testDepth
            && surfaces[surface].inverseDepthStepU >= surfaces[other].inverseDepthStepU
    }

    // `d_ziorigin + fv*d_zistepv` stays in float; adding `fu*d_zistepu` promotes to double.
    private func inverseDepth(of surface: ScanSurface, column: Double) -> Double {
        Double(surface.inverseDepthOrigin + currentRowFloat * surface.inverseDepthStepV)
            + column * Double(surface.inverseDepthStepU)
    }

    /// R_CleanupSpan: closes the frontmost surface at the right edge and resets every surface's depth count.
    private mutating func cleanupSpan() {
        let background = SurfaceSlot.background
        let front = surfaces[background].next
        let right = (edges[EdgeNode.tail].u) >> 20
        if right > surfaces[front].lastU { addSpan(to: front, from: surfaces[front].lastU, to: right) }
        var surface = front
        repeat {
            surfaces[surface].spanState = 0
            surface = surfaces[surface].next
        } while surface != background
    }
}
