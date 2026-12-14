// SPDX-License-Identifier: GPL-2.0-or-later
// The scan-line edge sorter's frame and row loop follows id Software's WinQuake r_edge.c (R_BeginEdgeFrame,
// R_ScanEdges). The per-edge work is `ScanState`'s, one mutating call per row.

extension SoftwareRenderer {
    /// Empties the edge and surface pools and the per-row edge lists (`R_BeginEdgeFrame`).
    func beginEdgeFrame() {
        scan.beginFrame(rows: projection.rect.y..<projection.rect.bottom)
        currentKey = 0
    }

    /// Walks the view row by row, turning the active edges into spans on each surface (`R_ScanEdges`).
    ///
    /// The surfaces are drawn whenever the span pool fills and once at the end. The method also starts the frame's count of undrawn pixels, ``ScanState/undrawnPixelCount``, again from 0.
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

    /// Turns one row's active edges into spans on the surfaces.
    ///
    /// This is the per-row work of `R_ScanEdges`: it begins the row in the scan state, then generates the
    /// spans for it.
    ///
    /// - Parameter row: The screen row to scan.
    private func scanRow(_ row: Int) {
        scan.beginRow(row)
        scan.generateSpans()
    }
}
