// SPDX-License-Identifier: GPL-2.0-or-later
// The scan-line edge sorter's pools and lists follow id Software's WinQuake r_edge.c (R_BeginEdgeFrame,
// R_InsertNewEdges, R_RemoveEdges, R_StepActiveU) and WinQuake's r_draw.c (R_EmitEdge's filing,
// R_EmitCachedEdge).
//
// They are a value of their own rather than stored properties of `SoftwareRenderer`: a class's stored
// properties are checked for exclusive access at run time on every read and write, which cost about 16% of a
// software frame in the edge loops. The renderer calls one mutating method per row or per edge, and the
// accesses inside it are checked when the code is compiled (Docs/performance.md).

/// The edge and surface pools, the spans collected from them, and the per-row edge lists of one frame.
struct ScanState: Sendable {
    var edges: [ScanEdge]
    var edgeCount = EdgeNode.firstEmitted
    var surfaces: [ScanSurface]
    var surfaceCount = SurfaceSlot.firstFace
    var spans: [Span]
    var spanCount = 0
    /// Each row's sorted chain of edges that start on it, and of edges that end on it.
    var newEdges: [Int?]
    var removeEdges: [Int?]
    var currentRow: Int32 = 0
    var currentRowFloat: Float = 0
    /// Whether one-pixel seams are closed (`ScanCapacity.closesSeams`).
    var closesSeams = false
    /// Pixels no surface covered, and faces, brush-clip pieces and spans a full pool dropped, this frame.
    var undrawnPixelCount = 0
    var poolRefusalCount = 0

    init(screenHeight: Int) {
        edges = Array(repeating: ScanEdge(), count: ScanLimits.edgeCapacity + EdgeNode.firstEmitted)
        surfaces = Array(repeating: ScanSurface(), count: ScanLimits.surfaceCapacity + SurfaceSlot.firstFace)
        spans = Array(repeating: Span(u: 0, v: 0, count: 0, next: nil), count: ScanLimits.spanCapacity)
        newEdges = Array(repeating: nil, count: screenHeight + 1)
        removeEdges = Array(repeating: nil, count: screenHeight + 1)
    }

    /// A new level's edge and surface pools.
    mutating func resizePools(to capacity: ScanCapacity) {
        edges = Array(repeating: ScanEdge(), count: capacity.edges + EdgeNode.firstEmitted)
        surfaces = Array(repeating: ScanSurface(), count: capacity.surfaces + SurfaceSlot.firstFace)
        closesSeams = capacity.closesSeams
    }

    /// The per-row lists for a screen of another height (VID_SetMode).
    mutating func resizeRows(toScreenHeight height: Int) {
        newEdges = Array(repeating: nil, count: height + 1)
        removeEdges = Array(repeating: nil, count: height + 1)
    }

    /// R_BeginEdgeFrame: empties the edge and surface pools and the view's per-row edge lists.
    mutating func beginFrame(rows: Range<Int>) {
        edgeCount = EdgeNode.firstEmitted
        surfaceCount = SurfaceSlot.firstFace
        surfaces[SurfaceSlot.background].spans = nil
        surfaces[SurfaceSlot.background].flags = .background
        surfaces[SurfaceSlot.background].key = SurfaceSlot.backgroundKey
        for row in rows {
            newEdges[row] = nil
            removeEdges[row] = nil
        }
    }

    // MARK: Filing emitted edges

    /// The end of R_EmitEdge: stores a new edge, files it under the row it starts on, sorted by column, and
    /// under the row it ends on.
    mutating func file(_ edge: ScanEdge, firstRow: Int, lastRow: Int, sortU: Int32) {
        let index = edgeCount
        edgeCount += 1
        insertNewEdge(index, edge: edge, row: firstRow, sortU: sortU)
        edges[index].nextRemoval = removeEdges[lastRow]
        removeEdges[lastRow] = index
    }

    // Trailing edges sort after leading edges at the same column. A row's chain ends at the sentinel node,
    // which never takes part in it.
    private mutating func insertNewEdge(_ index: Int, edge: ScanEdge, row: Int, sortU: Int32) {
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

    /// R_EmitCachedEdge: a map edge already emitted this frame now also bounds the newest surface. Returns the
    /// edge's nearest inverse depth.
    mutating func reuseEdge(_ index: Int) -> Float {
        if edges[index].trailingSurface == 0 {
            edges[index].trailingSurface = surfaceCount
        } else {
            edges[index].leadingSurface = surfaceCount
        }
        return edges[index].nearInverseDepth
    }

    // MARK: The active edge table

    /// The bracketing nodes of the active edge table, set at the start of each scan of `rect`.
    mutating func resetActiveEdgeTable(for rect: PixelRect) {
        edges[EdgeNode.head] = ScanEdge(
            u: Int32(rect.x) << 20, uStep: 0, previous: EdgeNode.head, next: EdgeNode.tail, trailingSurface: 0,
            leadingSurface: SurfaceSlot.background)
        edges[EdgeNode.tail] = ScanEdge(
            u: (Int32(rect.right) << 20) &+ SoftwareRenderer.fixed20Fraction, uStep: 0, previous: EdgeNode.head,
            next: EdgeNode.afterTail, trailingSurface: SurfaceSlot.background, leadingSurface: 0)
        // Its column of -1 makes the step loop stop when it reaches it.
        edges[EdgeNode.afterTail] = ScanEdge(
            u: -1, uStep: 0, previous: EdgeNode.tail, next: EdgeNode.sentinel)
        // `2000 << 24` overflows a C int; with wrapping it is this negative value.
        edges[EdgeNode.sentinel] = ScanEdge(
            u: Int32(truncatingIfNeeded: 2000 << 24), uStep: 0, previous: EdgeNode.afterTail,
            next: EdgeNode.sentinel)
    }

    /// The start of a row in R_ScanEdges: the background is open, and the row's new edges join the active list.
    mutating func beginRow(_ row: Int) {
        currentRow = Int32(row)
        currentRowFloat = Float(row)
        surfaces[SurfaceSlot.background].spanState = 1
        if let first = newEdges[row] { insertNewEdges(first, into: edges[EdgeNode.head].next) }
    }

    /// The end of a row in R_ScanEdges: the edges whose last row this was leave, and the rest step down a row.
    mutating func endRow(_ row: Int) {
        if let first = removeEdges[row] { removeEdgeList(first) }
        if edges[EdgeNode.head].next != EdgeNode.tail { stepActiveEdges(from: edges[EdgeNode.head].next) }
    }

    /// Forgets every surface's spans once they are drawn, so the span pool starts again.
    mutating func clearSpans() {
        for index in SurfaceSlot.background..<surfaceCount { surfaces[index].spans = nil }
        spanCount = 0
    }

    /// R_InsertNewEdges: merges a row's sorted new edges into the sorted active list.
    private mutating func insertNewEdges(_ first: Int, into list: Int) {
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
    private mutating func removeEdgeList(_ first: Int) {
        var removing: Int? = first
        while let edge = removing {
            edges[edges[edge].next].previous = edges[edge].previous
            edges[edges[edge].previous].next = edges[edge].next
            removing = edges[edge].nextRemoval
        }
    }

    /// R_StepActiveU: advances every active edge one row and re-sorts any that passed its neighbour.
    private mutating func stepActiveEdges(from first: Int) {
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
}
