// SPDX-License-Identifier: GPL-2.0-or-later
// Keeping the surfaces under the scan position sorted front to back follows id Software's WinQuake
// r_edge.c (R_LeadingEdge, R_TrailingEdge).

extension SoftwareRenderer {
    /// R_TrailingEdge: a surface ends here; if it was in front, its span closes and the next one's starts.
    func trailingEdge(surface: Int, edge: Int) {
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
    func leadingEdge(_ edge: Int) {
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
        guard capacity.closesSeams, other == SurfaceSlot.background else { return false }
        let start = surfaces[other].lastU
        return column &- start == 1 && start > edges[EdgeNode.head].u >> 20
    }

    // Brush entities in one leaf share a key, so their order comes from depth at the edge: in front if
    // nearer by more than 1%, or within 1% and getting nearer faster to the right.
    private func submodelSortsInFront(_ surface: Int, of other: Int, at edge: Int) -> Bool {
        let column = Double(Float(edges[edge].u &- Self.fixed20Fraction)) * (1.0 / Double(Self.fixed20One))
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
}
