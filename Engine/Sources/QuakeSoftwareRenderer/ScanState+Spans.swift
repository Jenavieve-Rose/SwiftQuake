// SPDX-License-Identifier: GPL-2.0-or-later
// Turning one row's active edges into spans follows id Software's WinQuake r_edge.c (R_GenerateSpans,
// R_LeadingEdge, R_TrailingEdge, R_CleanupSpan).

extension ScanState {
    /// Walks one row's edges from left to right, opening and closing surfaces (`R_GenerateSpans`).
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
    ///
    /// The span is stored at ``ScanState/spanCount`` on the current row and becomes the newest of the
    /// surface's chain. Once the span pool is full the span is dropped instead, and counted in
    /// ``ScanState/poolRefusalCount``. The pixels of a dropped span, and of any span on the background surface,
    /// are added to ``ScanState/undrawnPixelCount``.
    ///
    /// - Parameters:
    ///   - surface: The index of the surface that owns the span.
    ///   - start: The column of the span's first pixel.
    ///   - end: The column just past the span's last pixel.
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

    /// Ends a surface at an edge (`R_TrailingEdge`).
    ///
    /// If the surface was in front, its span closes and the next one's starts.
    ///
    /// - Parameters:
    ///   - surface: The index of the surface that ends at the edge.
    ///   - edge: The index of the edge, whose column is where the surface ends.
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

    /// Starts a surface at an edge (`R_LeadingEdge`).
    ///
    /// The surface is inserted by key, and if it lands in front the span of the surface it covers closes.
    ///
    /// Under the extended profile a one-pixel seam of background is the exception: the background gets no span
    /// for it, and the new surface starts one pixel early instead (see ``closesSeam(before:behind:)``).
    ///
    /// - Parameter edge: The index of the edge, whose leading surface starts at its column. An edge with no
    ///   leading surface changes nothing.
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

    /// Returns `true` if the background behind a surface that starts is a one-pixel seam for that surface to
    /// take; otherwise, `false`.
    ///
    /// Under the extended profile, a single background pixel between a surface that ended and one that starts is
    /// a seam, not a view past the world's edge: the new surface takes it. Background at the view's left edge
    /// stays. The answer is always `false` while ``ScanState/closesSeams`` is off, as it is under the classic
    /// profile, so the pixel stays background as in WinQuake.
    ///
    /// - Parameters:
    ///   - column: The column where the new surface starts.
    ///   - other: The index of the surface that was in front up to that column.
    /// - Returns: Whether the new surface takes the pixel before `column`.
    private func closesSeam(before column: Int32, behind other: Int) -> Bool {
        guard closesSeams, other == SurfaceSlot.background else { return false }
        let start = surfaces[other].lastU
        return column &- start == 1 && start > edges[EdgeNode.head].u >> 20
    }

    /// Returns `true` if a brush-entity surface sorts in front of another with the same key at an edge;
    /// otherwise, `false`.
    ///
    /// Brush entities in one leaf share a key, so their order comes from depth at the edge: in front if
    /// nearer by more than 1%, or within 1% and getting nearer faster to the right.
    ///
    /// - Parameters:
    ///   - surface: The index of the surface being inserted.
    ///   - other: The index of the surface with the same key that it is compared with.
    ///   - edge: The index of the edge where `surface` starts; the depths are compared at its column.
    /// - Returns: Whether `surface` is in front of `other`.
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

    /// Returns a surface's inverse depth (1/z) at a column of the current row.
    ///
    /// `d_ziorigin + fv*d_zistepv` stays in float; adding `fu*d_zistepu` promotes to double, as it does in C.
    ///
    /// - Parameters:
    ///   - surface: The surface whose depth plane is evaluated.
    ///   - column: The column, in pixels, to evaluate at.
    /// - Returns: 1/z of the surface at that column and the current row.
    private func inverseDepth(of surface: ScanSurface, column: Double) -> Double {
        Double(surface.inverseDepthOrigin + currentRowFloat * surface.inverseDepthStepV)
            + column * Double(surface.inverseDepthStepU)
    }

    /// Closes the frontmost surface at the right edge and resets the depth count of every surface still open
    /// (`R_CleanupSpan`).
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
