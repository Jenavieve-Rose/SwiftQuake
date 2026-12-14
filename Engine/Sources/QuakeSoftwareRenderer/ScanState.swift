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
///
/// The renderer emits each polygon edge into ``edges`` with ``file(_:firstRow:lastRow:sortU:)``, which links it
/// into a per-row chain. ``SoftwareRenderer`` then scans the view row by row: ``beginRow(_:)`` merges the row's
/// new edges into the active edge table (a doubly linked list through ``edges``, sorted by column), ``generateSpans()``
/// walks that table to cut each row into spans owned by the nearest surface, and ``endRow(_:)`` drops the edges
/// that finish and steps the rest down a row. Indices rather than references link everything, so the pools
/// are plain arrays and the whole state is one value that the renderer mutates through one call per row.
///
/// The edge and surface pools start at WinQuake's sizes, and ``resizePools(to:)`` makes them afresh for each
/// level. Under the classic profile they stay that size, and a face that doesn't fit is dropped. Under the
/// extended profile the renderer doubles them when a face needs more room. The span pool's size is always
/// ``ScanLimits/spanCapacity``. ``undrawnPixelCount`` and ``poolRefusalCount`` report what a frame left out.
///
/// The first few slots of each pool are reserved: see ``EdgeNode`` and ``SurfaceSlot``.
///
/// ```swift
/// var scan = ScanState(screenHeight: 200)
/// scan.beginFrame(rows: 0..<200)
/// scan.resetActiveEdgeTable(for: rect)
/// scan.beginRow(row)
/// scan.generateSpans()
/// scan.endRow(row)
/// ```
struct ScanState: Sendable {
    /// The edge pool: the four reserved list nodes (``EdgeNode``), then the frame's emitted edges.
    var edges: [ScanEdge]

    /// The number of edge slots in use, including the reserved nodes; the index the next emitted edge takes.
    var edgeCount = EdgeNode.firstEmitted

    /// The surface pool: the reserved slots (``SurfaceSlot``), then the frame's surfaces.
    var surfaces: [ScanSurface]

    /// The number of surface slots in use, including the reserved ones; the index the next surface takes.
    var surfaceCount = SurfaceSlot.firstFace

    /// The span pool that ``addSpan(to:from:to:)`` fills, linked from each surface's newest span.
    var spans: [Span]

    /// The number of spans in use, which is where the next span goes.
    var spanCount = 0

    /// Each row's sorted chain of edges that start on it, indexed by screen row, or `nil` when none start.
    var newEdges: [Int?]

    /// Each row's chain of edges that end on it, indexed by screen row, or `nil` when none end.
    var removeEdges: [Int?]

    /// The row being scanned, stamped into the spans made on it.
    var currentRow: Int32 = 0

    /// ``currentRow`` as a float, for the depth calculation of surfaces that share a sort key.
    var currentRowFloat: Float = 0

    /// A Boolean value that indicates whether one-pixel seams of background between surfaces are closed
    /// (``ScanCapacity/closesSeams``).
    ///
    /// ``resizePools(to:)`` sets it for each level: `true` under the extended profile, `false` under the classic.
    var closesSeams = false

    /// The number of pixels of the view that no surface covered in this frame's scan.
    ///
    /// It counts the pixels of the background's spans and of the spans a full pool dropped. The renderer sets
    /// it back to 0 at the start of each scan.
    var undrawnPixelCount = 0

    /// The number of faces, brush-clip pieces and spans that a full pool dropped this frame.
    ///
    /// The renderer sets it back to 0 as it sets up each frame.
    var poolRefusalCount = 0

    /// Creates an empty state for a screen `screenHeight` rows tall.
    ///
    /// The pools are allocated at the sizes in ``ScanLimits``, which are the classic profile's.
    /// ``resizePools(to:)`` makes the edge and surface pools afresh when a level loads.
    ///
    /// - Parameter screenHeight: The screen's height in rows.
    init(screenHeight: Int) {
        edges = Array(repeating: ScanEdge(), count: ScanLimits.edgeCapacity + EdgeNode.firstEmitted)
        surfaces = Array(repeating: ScanSurface(), count: ScanLimits.surfaceCapacity + SurfaceSlot.firstFace)
        spans = Array(repeating: Span(u: 0, v: 0, count: 0, next: nil), count: ScanLimits.spanCapacity)
        newEdges = Array(repeating: nil, count: screenHeight + 1)
        removeEdges = Array(repeating: nil, count: screenHeight + 1)
    }

    /// Replaces the edge and surface pools with empty ones of a new level's sizes.
    ///
    /// The reserved slots are added to the sizes in `capacity`, and ``closesSeams`` is taken from it. The span
    /// pool and the per-row lists are left alone.
    ///
    /// ```swift
    /// capacity = ScanCapacity(level.profile)
    /// scan.resizePools(to: capacity)
    /// ```
    ///
    /// - Parameter capacity: The pool sizes of the level's profile, and whether it closes seams.
    mutating func resizePools(to capacity: ScanCapacity) {
        edges = Array(repeating: ScanEdge(), count: capacity.edges + EdgeNode.firstEmitted)
        surfaces = Array(repeating: ScanSurface(), count: capacity.surfaces + SurfaceSlot.firstFace)
        closesSeams = capacity.closesSeams
    }

    /// Replaces the per-row lists with empty ones for a screen of another height (VID_SetMode).
    ///
    /// - Parameter height: The new screen height in rows.
    mutating func resizeRows(toScreenHeight height: Int) {
        newEdges = Array(repeating: nil, count: height + 1)
        removeEdges = Array(repeating: nil, count: height + 1)
    }

    /// Empties the edge and surface pools and the view's per-row edge lists (`R_BeginEdgeFrame`).
    ///
    /// Call it once at the start of each frame, before any edge is filed. The background surface is reset to
    /// have no spans and the key that sorts it behind everything.
    ///
    /// - Parameter rows: The screen rows of the view, whose edge lists are cleared.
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

    /// Stores a new edge and files it under the row it starts on, sorted by column, and under the row it ends
    /// on.
    ///
    /// The edge goes into the next free slot, `edgeCount`, which then advances. The pool isn't checked for
    /// being full here: the renderer makes sure of the room, or drops the face, before it emits a face's edges.
    ///
    /// ```swift
    /// scan.file(edge, firstRow: Int(firstRow), lastRow: Int(lastRow), sortU: sortU)
    /// ```
    ///
    /// - Parameters:
    ///   - edge: The edge to store.
    ///   - firstRow: The row the edge starts on.
    ///   - lastRow: The row the edge ends on.
    ///   - sortU: The 12.20 column the edge sorts by among the row's new edges.
    mutating func file(_ edge: ScanEdge, firstRow: Int, lastRow: Int, sortU: Int32) {
        let index = edgeCount
        edgeCount += 1
        insertNewEdge(index, edge: edge, row: firstRow, sortU: sortU)
        edges[index].nextRemoval = removeEdges[lastRow]
        removeEdges[lastRow] = index
    }

    /// Stores `edge` at `index` and links it into the row's sorted chain of new edges.
    ///
    /// Trailing edges sort after leading edges at the same column. A row's chain ends at the sentinel node,
    /// which never takes part in it.
    ///
    /// - Parameters:
    ///   - index: The slot to store the edge in.
    ///   - edge: The edge to store.
    ///   - row: The row whose chain the edge joins.
    ///   - sortU: The 12.20 column the edge sorts by.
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

    /// Makes a map edge already emitted this frame also bound the newest surface, as `R_EmitCachedEdge` does.
    ///
    /// Returns the edge's nearest inverse depth.
    ///
    /// The newest surface (`surfaceCount`) is recorded on the edge as its trailing surface if it has none yet,
    /// and otherwise as its leading surface.
    ///
    /// - Parameter index: The slot of the edge that was emitted for the map edge.
    /// - Returns: The edge's nearest inverse depth (1/z), for the new surface's own nearest depth.
    mutating func reuseEdge(_ index: Int) -> Float {
        if edges[index].trailingSurface == 0 {
            edges[index].trailingSurface = surfaceCount
        } else {
            edges[index].leadingSurface = surfaceCount
        }
        return edges[index].nearInverseDepth
    }

    // MARK: The active edge table

    /// Sets the bracketing nodes of the active edge table for a scan of `rect`.
    ///
    /// Call it at the start of each scan. The head sits at the view's left edge and opens the background; the
    /// tail sits just past the right edge and closes it. Two more nodes follow: one whose column of -1 stops
    /// the stepping loop, and the sentinel with the largest column, which ends every sorted chain.
    ///
    /// - Parameter rect: The view rectangle, in screen pixels.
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

    /// Opens the background and adds the row's new edges to the active list, as `R_ScanEdges` does at the
    /// start of a row.
    ///
    /// - Parameter row: The screen row about to be scanned.
    mutating func beginRow(_ row: Int) {
        currentRow = Int32(row)
        currentRowFloat = Float(row)
        surfaces[SurfaceSlot.background].spanState = 1
        if let first = newEdges[row] { insertNewEdges(first, into: edges[EdgeNode.head].next) }
    }

    /// Removes the edges whose last row this was and steps the rest down a row, as `R_ScanEdges` does at the
    /// end of a row.
    ///
    /// - Parameter row: The screen row just scanned.
    mutating func endRow(_ row: Int) {
        if let first = removeEdges[row] { removeEdgeList(first) }
        if edges[EdgeNode.head].next != EdgeNode.tail { stepActiveEdges(from: edges[EdgeNode.head].next) }
    }

    /// Forgets every surface's spans once they are drawn, so the span pool starts again.
    mutating func clearSpans() {
        for index in SurfaceSlot.background..<surfaceCount { surfaces[index].spans = nil }
        spanCount = 0
    }

    /// Merges a row's sorted new edges into the sorted active list (`R_InsertNewEdges`).
    ///
    /// - Parameters:
    ///   - first: The first edge of the row's sorted chain of new edges.
    ///   - list: The edge to start searching from in the active list, normally the head's successor.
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

    /// Unlinks the edges whose last row this was (`R_RemoveEdges`).
    ///
    /// - Parameter first: The first edge of the row's removal chain, which links through `nextRemoval`.
    private mutating func removeEdgeList(_ first: Int) {
        var removing: Int? = first
        while let edge = removing {
            edges[edges[edge].next].previous = edges[edge].previous
            edges[edges[edge].previous].next = edges[edge].next
            removing = edges[edge].nextRemoval
        }
    }

    /// Advances every active edge one row and re-sorts any that passed its neighbour (`R_StepActiveU`).
    ///
    /// - Parameter first: The first active edge after the head.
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
