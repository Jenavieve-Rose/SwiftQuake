// SPDX-License-Identifier: GPL-2.0-or-later
// The affine triangle rasterizer follows id Software's WinQuake d_polyse.c (D_DrawNonSubdiv,
// D_PolysetSetEdgeTable, D_RasterizeAliasPolySmooth, D_PolysetCalcGradients, D_PolysetScanLeftEdge,
// D_PolysetSetUpForLineScan, D_PolysetDrawSpans8) and mathlib.c (FloorDivMod, whose results adivtab.h caches).

/// One row of a triangle as the left edge leaves it (`spanpackage_t`): where it starts and what it carries.
struct AliasSpanPackage {
    var destination = 0
    var count: Int32 = 0
    var texel = 0
    var sFraction: Int32 = 0
    var tFraction: Int32 = 0
    var light: Int32 = 0
    var depth: Int32 = 0
}

/// A Bresenham-style edge stepper: whole steps plus an error term (`ubasestep`, `errorterm`…).
struct EdgeStepper {
    var baseStep: Int32 = 0
    var error: Int32 = 0
    var errorUp: Int32 = 0
    var errorDown: Int32 = 0

    /// D_PolysetSetUpForLineScan with floor division.
    init(from start: SIMD2<Int32>, to end: SIMD2<Int32>) {
        let across = end.x &- start.x
        let down = end.y &- start.y
        error = -1
        errorDown = down
        guard down != 0 else { return }
        var quotient = across / down
        var remainder = across % down
        if remainder != 0 && ((remainder < 0) != (down < 0)) {
            quotient -= 1
            remainder += down
        }
        baseStep = quotient
        errorUp = remainder
    }

    init() {}

    /// Advances one row; true when the edge takes the extra step this row.
    @inline(__always)
    mutating func step() -> Bool {
        error &+= errorUp
        guard error >= 0 else { return false }
        error &-= errorDown
        return true
    }
}

/// The span rasterizer's per-triangle state: gradients, steps and the span packages it fills.
struct AliasRasterizer {
    /// Spans for the tallest triangle, plus the end marker (`DPS_MAXSPANS`).
    static let packageCapacity = ScreenGeometry.maximumHeight + 2
    static let endMarker: Int32 = -999_999

    var packages = [AliasSpanPackage](repeating: AliasSpanPackage(), count: packageCapacity)
    var points: [3 of FinalVertex] = .init(repeating: FinalVertex())
    var gradients = AliasGradients()
    var stepper = EdgeStepper()
    var spanCount: Int32 = 0
    var countExtraStep: Int32 = 0
    /// `screenwidth`: bytes from one row of the framebuffer to the next.
    var rowWidth = ViewProjection.screenWidth

    /// D_DrawNonSubdiv for one triangle: cull back faces by winding, fix the seam, then rasterize.
    mutating func drawSpans<Target: AliasDrawTarget>(
        _ first: FinalVertex, _ second: FinalVertex, _ third: FinalVertex, facesFront: Bool, setup: AliasDrawSetup,
        into framebuffer: inout Target
    ) {
        let downward: Int32 = (first.y &- second.y) &* (first.x &- third.x)
        let across: Int32 = (first.x &- second.x) &* (first.y &- third.y)
        let denominator = downward &- across
        guard denominator < 0 else { return }
        rowWidth = framebuffer.rowWidth
        points = [first, second, third]
        if !facesFront {
            for index in 0..<3 where points[index].flags.contains(.onSeam) {
                points[index].s &+= setup.seamAdjust
            }
        }
        let table = AliasEdgeTable.select(points)
        gradients = AliasGradients(points: points, denominator: denominator, skinWidth: setup.skinWidth)
        rasterize(table, setup: setup, into: &framebuffer)
    }

    // D_RasterizeAliasPolySmooth: walk the left edges into packages, then the right edges to draw them.
    private mutating func rasterize<Target: AliasDrawTarget>(
        _ table: AliasEdgeTable, setup: AliasDrawSetup, into framebuffer: inout Target
    ) {
        let leftTop = points[table.left[0]]
        let rightTop = points[table.right[0]]
        let leftBottom = points[table.left[1]]
        let rightBottom = points[table.right[1]]
        let rightHeight = rightBottom.y &- rightTop.y
        var written = 0
        scanLeftEdge(
            from: leftTop, to: leftBottom, rightX: rightTop.x, keepsFraction: true, setup: setup, written: &written)
        if table.leftEdgeCount == 2 {
            scanLeftEdge(
                from: leftBottom, to: points[table.left[2]], rightX: rightTop.x, keepsFraction: false, setup: setup,
                written: &written)
        }
        stepper = EdgeStepper(from: SIMD2(rightTop.x, rightTop.y), to: SIMD2(rightBottom.x, rightBottom.y))
        spanCount = 0
        countExtraStep = stepper.baseStep &+ 1
        let firstEnd = Int(rightHeight)
        guard packages.indices.contains(firstEnd) else { return }
        let originalCount = packages[firstEnd].count
        packages[firstEnd].count = Self.endMarker
        drawPackages(from: 0, setup: setup, into: &framebuffer)
        guard table.rightEdgeCount == 2 else { return }
        packages[firstEnd].count = originalCount
        let lowerRight = points[table.right[2]]
        spanCount = rightBottom.x &- rightTop.x
        stepper = EdgeStepper(from: SIMD2(rightBottom.x, rightBottom.y), to: SIMD2(lowerRight.x, lowerRight.y))
        countExtraStep = stepper.baseStep &+ 1
        let secondEnd = firstEnd + Int(lowerRight.y &- rightBottom.y)
        guard packages.indices.contains(secondEnd) else { return }
        packages[secondEnd].count = Self.endMarker
        drawPackages(from: firstEnd, setup: setup, into: &framebuffer)
    }
}
