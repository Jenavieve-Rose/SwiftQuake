// SPDX-License-Identifier: GPL-2.0-or-later
// The scan-line edge sorter's frame and row loop follows id Software's WinQuake r_edge.c (R_BeginEdgeFrame,
// R_ScanEdges). The per-edge work is `ScanState`'s, one mutating call per row.

extension SoftwareRenderer {
    /// R_BeginEdgeFrame: empties the edge and surface pools and the per-row edge lists.
    func beginEdgeFrame() {
        scan.beginFrame(rows: projection.rect.y..<projection.rect.bottom)
        currentKey = 0
    }

    /// R_ScanEdges: walks the view row by row, turning the active edges into spans on each surface, and
    /// draws the surfaces whenever the span pool fills and once at the end.
    func scanEdges() {
        let rect = projection.rect
        scan.spanCount = 0
        scan.undrawnPixelCount = 0
        let spanLimit = ScanLimits.spanCapacity - rect.width
        scan.resetActiveEdgeTable(for: rect)
        let lastRow = max(rect.y, rect.bottom - 1)
        for row in rect.y..<lastRow {
            scanRow(row)
            if scan.spanCount >= spanLimit {
                drawSurfaces()
                scan.clearSpans()
            }
            scan.endRow(row)
        }
        scanRow(lastRow)
        drawSurfaces()
    }

    private func scanRow(_ row: Int) {
        scan.beginRow(row)
        scan.generateSpans()
    }
}
