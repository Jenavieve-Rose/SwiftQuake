// SPDX-License-Identifier: GPL-2.0-or-later
// The affine triangle rasterizer follows id Software's WinQuake d_polyse.c (D_DrawNonSubdiv,
// D_PolysetSetEdgeTable, D_RasterizeAliasPolySmooth, D_PolysetCalcGradients, D_PolysetScanLeftEdge,
// D_PolysetSetUpForLineScan, D_PolysetDrawSpans8) and mathlib.c (FloorDivMod, whose results adivtab.h caches).

/// One row of a triangle as the left edge leaves it (`spanpackage_t`): where it starts and what it carries.
///
/// ``AliasRasterizer/scanLeftEdge(from:to:rightX:keepsFraction:setup:written:)`` fills one package for each
/// row of a triangle, walking down the left edge. ``AliasRasterizer/drawPackages(from:setup:into:)`` then
/// walks the right edge, subtracts each package's ``count`` from the span's width, and turns the package
/// into an ``AliasSpanRun``. The package holds the values at the row's first pixel only; the steps across
/// the row are the same for every row, so they live in ``AliasGradients``.
///
/// A package can also be the end marker: the rasterizer sets ``count`` to ``AliasRasterizer/endMarker`` on
/// the package that follows the last row it wants drawn.
///
/// ```swift
/// packages[written] = AliasSpanPackage(
///     destination: Int(top.y) * rowWidth + Int(top.x), count: top.x &- rightX,
///     texel: Int((top.s >> 16) &+ (top.t >> 16) &* setup.skinWidth), sFraction: top.s & 0xFFFF,
///     tFraction: top.t & 0xFFFF, light: top.light, depth: top.depth)
/// ```
struct AliasSpanPackage {
    /// The offset of the row's first pixel in the screen: its row times the row width, plus its column.
    var destination = 0

    /// The left edge's column minus the right edge's starting column, in pixels.
    ///
    /// The drawing pass subtracts this from the right edge's running column to get the number of pixels in
    /// the row. A package that holds ``AliasRasterizer/endMarker`` here ends a run of rows instead.
    var count: Int32 = 0

    /// The offset in the skin of the texel at the row's first pixel.
    var texel = 0

    /// The fraction of a texel across the skin at the first pixel, in 65536ths.
    var sFraction: Int32 = 0

    /// The fraction of a texel down the skin at the first pixel, in 65536ths.
    var tFraction: Int32 = 0

    /// The light at the first pixel: a colormap row times 256, with a fraction in the low 8 bits.
    ///
    /// A lower value is brighter.
    var light: Int32 = 0

    /// The inverse depth at the first pixel, with the depth buffer's value in the high 16 bits.
    var depth: Int32 = 0
}

/// A Bresenham-style edge stepper: whole steps plus an error term (`ubasestep`, `errorterm`…).
///
/// An edge from one vertex to another moves a fixed number of columns for each row, with a remainder. The
/// stepper keeps the whole part in ``baseStep`` and the remainder as a fraction (``errorUp`` over
/// ``errorDown``) that builds up in ``error``. When the error reaches 0 or more, the edge takes one extra
/// column that row and the error drops by ``errorDown``. The rasterizer uses one stepper for the left
/// edge, then reuses it for each right edge.
///
/// ```swift
/// var stepper = EdgeStepper(from: SIMD2(rightTop.x, rightTop.y), to: SIMD2(rightBottom.x, rightBottom.y))
/// let columns = stepper.baseStep &+ (stepper.step() ? 1 : 0)
/// ```
struct EdgeStepper {
    /// The whole columns the edge moves each row, rounded down (`ubasestep`).
    ///
    /// It is negative for an edge that leans left as it goes down.
    var baseStep: Int32 = 0

    /// The running remainder, from -1 up to just below 0 between rows (`errorterm`).
    ///
    /// It starts at -1, so the first row only takes the extra column if ``errorUp`` is large enough.
    var error: Int32 = 0

    /// The remainder added to ``error`` each row, between 0 and ``errorDown`` (`erroradjustup`).
    var errorUp: Int32 = 0

    /// The edge's height in rows, which ``error`` loses when the edge takes an extra column
    /// (`erroradjustdown`).
    var errorDown: Int32 = 0

    /// Creates the stepper for an edge from `start` to `end`, rounding the division down.
    ///
    /// The setup follows WinQuake's `D_PolysetSetUpForLineScan` (`d_polyse.c`), with a floor division where
    /// the C code uses the `FloorDivMod` of `mathlib.c`. An edge with no height gets a base step of 0 and no
    /// remainder.
    ///
    /// - Parameters:
    ///   - start: The edge's upper end, as a column and a row in pixels.
    ///   - end: The edge's lower end, as a column and a row in pixels.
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

    /// Creates a stepper with every member 0.
    init() {}

    /// Advances the edge one row, and returns `true` if it takes an extra column on that row.
    ///
    /// The edge's column change for the row is ``baseStep``, plus 1 when this returns `true`.
    ///
    /// - Returns: `true` if the edge takes the extra column this row; otherwise, `false`.
    @inline(__always)
    mutating func step() -> Bool {
        error &+= errorUp
        guard error >= 0 else { return false }
        error &-= errorDown
        return true
    }
}

/// The span rasterizer's per-triangle state: gradients, steps and the span packages it fills.
///
/// The rasterizer draws a triangle of an alias model in two passes, as WinQuake's `D_DrawNonSubdiv`
/// (`d_polyse.c`) does. The first pass walks the left edge from top to bottom and fills an
/// ``AliasSpanPackage`` for each row. The second walks the right edge and, with the width it finds, hands
/// each row to an ``AliasDrawTarget`` as an ``AliasSpanRun``. A model drawn by subdivision is drawn point
/// by point instead (see ``drawPoints(_:setup:view:into:)`` and
/// ``drawSubdivided(_:_:_:facesFront:setup:into:)``), as WinQuake's `D_PolysetDraw` chooses.
///
/// One rasterizer is reused for every triangle of a frame, so its buffers aren't reallocated. Its members
/// are the scratch state of the triangle in progress, and mean nothing between triangles.
///
/// ```swift
/// var rasterizer = AliasRasterizer()
/// rasterizer.drawSpans(corners[0], corners[1], corners[2], facesFront: true, setup: setup, into: &framebuffer)
/// ```
struct AliasRasterizer {
    /// Spans for the tallest triangle, plus the end marker (`DPS_MAXSPANS`).
    static let packageCapacity = ScreenGeometry.maximumHeight + 2

    /// The value of ``AliasSpanPackage/count`` that marks the package after a triangle's last row.
    static let endMarker: Int32 = -999_999

    /// The rows of the triangle in progress, from the top, filled by the left edge's scan.
    var packages = [AliasSpanPackage](repeating: AliasSpanPackage(), count: packageCapacity)

    /// The corners of the triangle in progress, after the skin-seam fix.
    var points: [3 of FinalVertex] = .init(repeating: FinalVertex())

    /// How the skin position, light and depth change across and down the triangle in progress.
    var gradients = AliasGradients()

    /// The edge being walked: the left edge during the first pass, then each right edge in turn.
    var stepper = EdgeStepper()

    /// The running column of the right edge relative to its first column, in pixels.
    ///
    /// Subtracting a row's ``AliasSpanPackage/count`` from it gives the row's width.
    var spanCount: Int32 = 0

    /// The change in ``spanCount`` on a row where ``stepper`` takes its extra column.
    var countExtraStep: Int32 = 0

    /// The number of pixels from one row of the framebuffer to the next (`screenwidth`).
    var rowWidth = ViewProjection.screenWidth

    /// Draws one triangle as spans, unless it faces away from the camera.
    ///
    /// This follows WinQuake's `D_DrawNonSubdiv` (`d_polyse.c`). A triangle whose corners wind the wrong
    /// way is culled by the sign of the denominator that the gradients divide by. On the way, the skin's
    /// seam is fixed for back-facing triangles, the edge table is chosen, and the gradients are worked out.
    /// The rows are then drawn through `framebuffer`.
    ///
    /// ```swift
    /// var rasterizer = AliasRasterizer()
    /// rasterizer.drawSpans(corners[0], corners[1], corners[2], facesFront: true, setup: setup, into: &framebuffer)
    /// ```
    ///
    /// - Parameters:
    ///   - first: The triangle's first corner.
    ///   - second: The triangle's second corner.
    ///   - third: The triangle's third corner.
    ///   - facesFront: Whether the triangle faces the front of the model. A back-facing triangle moves each
    ///     seam corner's `s` by ``AliasDrawSetup/seamAdjust``.
    ///   - setup: The skin and shading values of the model the triangle belongs to.
    ///   - framebuffer: The target that receives each row. Its ``AliasDrawTarget/rowWidth`` replaces
    ///     ``rowWidth`` for the triangle.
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

    /// Fills the packages from the left edges of the triangle, then draws them by walking the right edges.
    ///
    /// This follows WinQuake's `D_RasterizeAliasPolySmooth` (`d_polyse.c`). The edge table says which
    /// corners start and end each edge. A triangle has one or two left edges and one or two right edges;
    /// the second right edge is drawn from the rows after the first one's.
    ///
    /// - Parameters:
    ///   - table: Which corners start, bend and end the left and right edges.
    ///   - setup: The skin and shading values of the model the triangle belongs to.
    ///   - framebuffer: The target that receives each row.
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
