// SPDX-License-Identifier: GPL-2.0-or-later
// The scan-line edge sorter follows id Software's WinQuake r_edge.c (R_BeginEdgeFrame, R_InsertNewEdges,
// R_RemoveEdges, R_StepActiveU, R_ScanEdges, R_GenerateSpans, R_CleanupSpan).

extension SoftwareRenderer {
    /// R_BeginEdgeFrame: empties the edge and surface pools and the per-row edge lists.
    func beginEdgeFrame() {
        edgeCount = EdgeNode.firstEmitted
        surfaceCount = SurfaceSlot.firstFace
        surfaces[SurfaceSlot.background].spans = nil
        surfaces[SurfaceSlot.background].flags = .background
        surfaces[SurfaceSlot.background].key = SurfaceSlot.backgroundKey
        currentKey = 0
        for row in projection.rect.y..<projection.rect.bottom {
            newEdges[row] = nil
            removeEdges[row] = nil
        }
    }

    /// R_InsertNewEdges: merges a row's sorted new edges into the sorted active list.
    private func insertNewEdges(_ first: Int, into list: Int) {
        var adding: Int? = first
        var position = list
        while let edge = adding {
            let following = edges[edge].next
            while edges[position].u < edges[edge].u { position = edges[position].next }
            edges[edge].next = position
            edges[edge].previous = edges[position].previous
            edges[edges[position].previous].next = edge
            edges[position].previous = edge
            adding = following == EdgeNode.sentinel ? nil : following
        }
    }

    /// R_RemoveEdges: unlinks the edges whose last row this was.
    private func removeEdgeList(_ first: Int) {
        var removing: Int? = first
        while let edge = removing {
            edges[edges[edge].next].previous = edges[edge].previous
            edges[edges[edge].previous].next = edges[edge].next
            removing = edges[edge].nextRemoval
        }
    }

    /// R_StepActiveU: advances every active edge one row and re-sorts any that passed its neighbour.
    private func stepActiveEdges(from first: Int) {
        var edge = first
        while true {
            edges[edge].u &+= edges[edge].uStep
            guard edges[edge].u < edges[edges[edge].previous].u else {
                edge = edges[edge].next
                continue
            }
            if edge == EdgeNode.afterTail { return }
            let following = edges[edge].next
            edges[edges[edge].next].previous = edges[edge].previous
            edges[edges[edge].previous].next = edges[edge].next
            var before = edges[edges[edge].previous].previous
            while edges[before].u > edges[edge].u { before = edges[before].previous }
            edges[edge].next = edges[before].next
            edges[edge].previous = before
            edges[edges[edge].next].previous = edge
            edges[before].next = edge
            edge = following
            if edge == EdgeNode.tail { return }
        }
    }

    // The bracketing nodes of the active edge table, set at the start of each scan.
    private func resetActiveEdgeTable() {
        let rect = projection.rect
        edges[EdgeNode.head] = ScanEdge(
            u: Int32(rect.x) << 20, uStep: 0, previous: EdgeNode.head, next: EdgeNode.tail, trailingSurface: 0,
            leadingSurface: SurfaceSlot.background)
        edges[EdgeNode.tail] = ScanEdge(
            u: (Int32(rect.right) << 20) &+ Self.fixed20Fraction, uStep: 0, previous: EdgeNode.head,
            next: EdgeNode.afterTail, trailingSurface: SurfaceSlot.background, leadingSurface: 0)
        // Its column of -1 makes the step loop stop when it reaches it.
        edges[EdgeNode.afterTail] = ScanEdge(
            u: -1, uStep: 0, previous: EdgeNode.tail, next: EdgeNode.sentinel)
        // `2000 << 24` overflows a C int; with wrapping it is this negative value.
        edges[EdgeNode.sentinel] = ScanEdge(
            u: Int32(truncatingIfNeeded: 2000 << 24), uStep: 0, previous: EdgeNode.afterTail,
            next: EdgeNode.sentinel)
    }

    /// R_ScanEdges: walks the view row by row, turning the active edges into spans on each surface, and
    /// draws the surfaces whenever the span pool fills and once at the end.
    func scanEdges() {
        let rect = projection.rect
        spanCount = 0
        undrawnPixelCount = 0
        let spanLimit = ScanLimits.spanCapacity - rect.width
        resetActiveEdgeTable()
        let lastRow = max(rect.y, rect.bottom - 1)
        for row in rect.y..<lastRow {
            scanRow(row)
            if spanCount >= spanLimit {
                drawSurfaces()
                for index in SurfaceSlot.background..<surfaceCount { surfaces[index].spans = nil }
                spanCount = 0
            }
            if let first = removeEdges[row] { removeEdgeList(first) }
            if edges[EdgeNode.head].next != EdgeNode.tail { stepActiveEdges(from: edges[EdgeNode.head].next) }
        }
        scanRow(lastRow)
        drawSurfaces()
    }

    private func scanRow(_ row: Int) {
        currentRow = Int32(row)
        currentRowFloat = Float(row)
        surfaces[SurfaceSlot.background].spanState = 1
        if let first = newEdges[row] { insertNewEdges(first, into: edges[EdgeNode.head].next) }
        generateSpans()
    }

    /// R_GenerateSpans: one row's edges, left to right, opening and closing surfaces.
    private func generateSpans() {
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
    func addSpan(to surface: Int, from start: Int32, to end: Int32) {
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

    /// R_CleanupSpan: closes the frontmost surface at the right edge and resets every surface's depth count.
    private func cleanupSpan() {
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
