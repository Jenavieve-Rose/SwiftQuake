// SPDX-License-Identifier: GPL-2.0-or-later
// Gradients, edge tables and the span loops follow id Software's WinQuake d_polyse.c (edgetables,
// D_PolysetSetEdgeTable, D_PolysetCalcGradients, D_PolysetScanLeftEdge, D_PolysetDrawSpans8), the portable
// C versions rather than the x86 ones.
import QuakeFoundation

/// Which corners start, bend and end the left and right edges of a triangle (`edgetable`).
///
/// Seen from the screen, a triangle's outline from its top corner to its bottom corner has a left side and
/// a right side, and each side is one edge or two (when the middle corner sticks out). The table names the
/// corners, by their position in the triangle's three vertices, that each side passes through, so the
/// rasterizer can walk each edge without sorting the vertices. There are twelve tables, one for each way
/// the corners' rows can compare, and ``select(_:)`` picks the right one.
///
/// ```swift
/// let table = AliasEdgeTable.select(points)
/// let leftTop = points[table.left[0]]
/// let leftBottom = points[table.left[1]]
/// ```
struct AliasEdgeTable {
    /// The number of edges on the left side: 1 or 2.
    let leftEdgeCount: Int

    /// The corners the left side passes through, from the top.
    ///
    /// Each is an index into the triangle's three vertices. Only the first `leftEdgeCount + 1` are used.
    let left: [3 of Int]

    /// The number of edges on the right side: 1 or 2.
    let rightEdgeCount: Int

    /// The corners the right side passes through, from the top.
    ///
    /// Each is an index into the triangle's three vertices. Only the first `rightEdgeCount + 1` are used.
    let right: [3 of Int]

    /// The twelve tables, in the order WinQuake's `edgetables` (`d_polyse.c`) lists them.
    private static let tables: [12 of AliasEdgeTable] = [
        AliasEdgeTable(leftEdgeCount: 1, left: [0, 2, 0], rightEdgeCount: 2, right: [0, 1, 2]),
        AliasEdgeTable(leftEdgeCount: 2, left: [1, 0, 2], rightEdgeCount: 1, right: [1, 2, 0]),
        AliasEdgeTable(leftEdgeCount: 1, left: [0, 2, 0], rightEdgeCount: 1, right: [1, 2, 0]),
        AliasEdgeTable(leftEdgeCount: 1, left: [1, 0, 0], rightEdgeCount: 2, right: [1, 2, 0]),
        AliasEdgeTable(leftEdgeCount: 2, left: [0, 2, 1], rightEdgeCount: 1, right: [0, 1, 0]),
        AliasEdgeTable(leftEdgeCount: 1, left: [2, 1, 0], rightEdgeCount: 1, right: [2, 0, 0]),
        AliasEdgeTable(leftEdgeCount: 1, left: [2, 1, 0], rightEdgeCount: 2, right: [2, 0, 1]),
        AliasEdgeTable(leftEdgeCount: 2, left: [2, 1, 0], rightEdgeCount: 1, right: [2, 0, 0]),
        AliasEdgeTable(leftEdgeCount: 1, left: [1, 0, 0], rightEdgeCount: 1, right: [1, 2, 0]),
        AliasEdgeTable(leftEdgeCount: 1, left: [2, 1, 0], rightEdgeCount: 1, right: [0, 1, 0]),
        AliasEdgeTable(leftEdgeCount: 1, left: [1, 0, 0], rightEdgeCount: 1, right: [2, 0, 0]),
        AliasEdgeTable(leftEdgeCount: 1, left: [0, 2, 0], rightEdgeCount: 1, right: [0, 1, 0]),
    ]

    /// Returns the table for a triangle, chosen from how its three corners' rows compare.
    ///
    /// This follows WinQuake's `D_PolysetSetEdgeTable` (`d_polyse.c`).
    ///
    /// ```swift
    /// let table = AliasEdgeTable.select(points)
    /// ```
    ///
    /// - Parameter points: The triangle's three corners. Only their `y` values are read.
    /// - Returns: The table that names the corners of each edge.
    static func select(_ points: [3 of FinalVertex]) -> AliasEdgeTable {
        let (first, second, third) = (points[0].y, points[1].y, points[2].y)
        var index = 0
        if first >= second {
            if first == second { return tables[first < third ? 2 : 5] }
            index = 1
        }
        if first == third { return tables[index != 0 ? 8 : 9] }
        if second == third { return tables[index != 0 ? 10 : 11] }
        if first > third { index += 2 }
        if second > third { index += 4 }
        return tables[index]
    }
}

/// How the skin position, light and inverse depth change per pixel across and per row down a triangle.
///
/// A triangle's `s`, `t`, light and depth vary linearly over it, so each changes by a fixed amount for
/// each pixel across (the `X` members) and each row down (the `Y` members). The values follow WinQuake's
/// `D_PolysetCalcGradients` (`d_polyse.c`). The skin positions are 16.16 fixed point, so ``sFractionX``
/// and ``tFractionX`` are their low 16 bits and ``texelStepX`` is the whole-texel part of both together.
///
/// ```swift
/// let gradients = AliasGradients(points: points, denominator: denominator, skinWidth: setup.skinWidth)
/// let lightAtNextPixel = light &+ gradients.lightX
/// ```
struct AliasGradients: Sendable {
    /// The change in light for each pixel across, as a colormap row times 256.
    var lightX: Int32 = 0

    /// The change in light for each row down.
    var lightY: Int32 = 0

    /// The change in the skin's `s` for each pixel across, in texels as 16.16 fixed point.
    var sX: Int32 = 0

    /// The change in the skin's `s` for each row down, in texels as 16.16 fixed point.
    var sY: Int32 = 0

    /// The change in the skin's `t` for each pixel across, in texels as 16.16 fixed point.
    var tX: Int32 = 0

    /// The change in the skin's `t` for each row down, in texels as 16.16 fixed point.
    var tY: Int32 = 0

    /// The change in inverse depth for each pixel across, on the scale of ``FinalVertex/depth``.
    var depthX: Int32 = 0

    /// The change in inverse depth for each row down.
    var depthY: Int32 = 0

    /// The fractional part of ``sX``: its low 16 bits.
    var sFractionX: Int32 = 0

    /// The fractional part of ``tX``: its low 16 bits.
    var tFractionX: Int32 = 0

    /// Whole texels to advance per pixel.
    ///
    /// It is the whole part of ``tX`` times the skin's width, plus the whole part of ``sX``.
    var texelStepX = 0

    /// Creates gradients that are all 0.
    init() {}

    /// Creates the gradients of a triangle.
    ///
    /// Each gradient comes from the differences of the first two corners from the third, divided by
    /// `denominator`.
    ///
    /// - Parameters:
    ///   - points: The triangle's three corners.
    ///   - denominator: The cross product of two of the triangle's edges, in square pixels. Its sign tells
    ///     which way the corners wind, and it is negative for every triangle the rasterizer draws.
    ///   - skinWidth: The skin's width in texels, which turns a row of the skin into a number of texels.
    init(points: [3 of FinalVertex], denominator: Int32, skinWidth: Int32) {
        let (first, second, third) = (points[0], points[1], points[2])
        let firstX = Float(first.x &- third.x)
        let firstY = Float(first.y &- third.y)
        let secondX = Float(second.x &- third.x)
        let secondY = Float(second.y &- third.y)
        let xInverse = Float(1.0 / Double(Float(denominator)))
        let yInverse = -xInverse
        func across(_ a: Int32, _ b: Int32) -> Float { (Float(b) * firstY - Float(a) * secondY) * xInverse }
        func down(_ a: Int32, _ b: Int32) -> Float { (Float(b) * firstX - Float(a) * secondX) * yInverse }
        let light = (first.light &- third.light, second.light &- third.light)
        lightX = CMath.ceiling(across(light.0, light.1))
        lightY = CMath.ceiling(down(light.0, light.1))
        let s = (first.s &- third.s, second.s &- third.s)
        sX = Int32(saturating: across(s.0, s.1))
        sY = Int32(saturating: down(s.0, s.1))
        let t = (first.t &- third.t, second.t &- third.t)
        tX = Int32(saturating: across(t.0, t.1))
        tY = Int32(saturating: down(t.0, t.1))
        let depth = (first.depth &- third.depth, second.depth &- third.depth)
        depthX = Int32(saturating: across(depth.0, depth.1))
        depthY = Int32(saturating: down(depth.0, depth.1))
        sFractionX = sX & 0xFFFF
        tFractionX = tX & 0xFFFF
        texelStepX = Int(skinWidth &* (tX >> 16) &+ (sX >> 16))
    }
}

/// The steps a left edge takes per row, whole and with the extra pixel (`d_*basestep`, `d_*extrastep`).
///
/// Going down one row moves the left edge across by some columns, and the package's values change by the
/// row's gradient plus that many columns' worth of the across gradient. The rasterizer makes two of these
/// for each edge: one for the edge's base step, and one for a row where it takes an extra column. Each
/// member is the amount to add to the same member of an ``AliasSpanPackage``.
private struct LeftEdgeSteps {
    /// The change in ``AliasSpanPackage/destination``: one row of the screen plus the columns moved.
    var destination = 0

    /// The change in ``AliasSpanPackage/count``: the columns moved.
    var count: Int32 = 0

    /// The change in ``AliasSpanPackage/texel``: the whole texels the skin position moves.
    var texel = 0

    /// The change in ``AliasSpanPackage/sFraction``, in 65536ths of a texel, before carrying into the texel.
    var sFraction: Int32 = 0

    /// The change in ``AliasSpanPackage/tFraction``, in 65536ths of a texel, before carrying into the texel.
    var tFraction: Int32 = 0

    /// The change in ``AliasSpanPackage/light``.
    var light: Int32 = 0

    /// The change in ``AliasSpanPackage/depth``.
    var depth: Int32 = 0

    /// Creates the steps for an edge that moves `across` columns each row.
    ///
    /// - Parameters:
    ///   - across: The columns the left edge moves to the next row, which can be negative.
    ///   - lightStepX: The light gradient across, already lowered by 1 for an edge that leans left.
    ///   - gradients: The triangle's gradients.
    ///   - skinWidth: The skin's width in texels.
    ///   - rowWidth: The number of pixels from one row of the screen to the next.
    init(across: Int32, lightStepX: Int32, gradients: AliasGradients, skinWidth: Int32, rowWidth: Int) {
        let s = gradients.sY &+ gradients.sX &* across
        let t = gradients.tY &+ gradients.tX &* across
        destination = rowWidth + Int(across)
        count = across
        texel = Int((s >> 16) &+ (t >> 16) &* skinWidth)
        sFraction = s & 0xFFFF
        tFraction = t & 0xFFFF
        light = gradients.lightY &+ lightStepX &* across
        depth = gradients.depthY &+ gradients.depthX &* across
    }
}

extension AliasRasterizer {
    /// Fills a package for each row of one left edge, with the row's first pixel and what it carries.
    ///
    /// This follows WinQuake's `D_PolysetScanLeftEdge` (`d_polyse.c`). The first package is the top
    /// corner's own values; each later one adds the edge's per-row steps (see ``EdgeStepper``). An edge
    /// that is one row high writes one package, and one that is no rows high writes none. Packages are
    /// written from index `written`, which moves on past them, and no more are written once ``packages``
    /// is full.
    ///
    /// - Parameters:
    ///   - top: The edge's upper corner.
    ///   - bottom: The edge's lower corner.
    ///   - rightX: The column of the right edge's first corner, which each package's
    ///     ``AliasSpanPackage/count`` is measured from.
    ///   - keepsFraction: Whether the first package keeps the top corner's `s` and `t` fractions. It is
    ///     `false` for the lower of two left edges, which starts at the middle corner.
    ///   - setup: The skin and shading values of the model, of which the skin's width is read.
    ///   - written: The index in ``packages`` of the next package to write, updated as packages are written.
    mutating func scanLeftEdge(
        from top: FinalVertex, to bottom: FinalVertex, rightX: Int32, keepsFraction: Bool, setup: AliasDrawSetup,
        written: inout Int
    ) {
        var height = bottom.y &- top.y
        var package = AliasSpanPackage(
            destination: Int(top.y) * rowWidth + Int(top.x), count: top.x &- rightX,
            texel: Int((top.s >> 16) &+ (top.t >> 16) &* setup.skinWidth),
            sFraction: keepsFraction ? top.s & 0xFFFF : 0, tFraction: keepsFraction ? top.t & 0xFFFF : 0,
            light: top.light, depth: top.depth)
        guard height > 1 else {
            if height == 1, written < packages.count {
                packages[written] = package
                written += 1
            }
            return
        }
        stepper = EdgeStepper(from: SIMD2(top.x, top.y), to: SIMD2(bottom.x, bottom.y))
        let lightStepX = stepper.baseStep < 0 ? gradients.lightX &- 1 : gradients.lightX
        let base = LeftEdgeSteps(
            across: stepper.baseStep, lightStepX: lightStepX, gradients: gradients, skinWidth: setup.skinWidth,
            rowWidth: rowWidth)
        let extra = LeftEdgeSteps(
            across: stepper.baseStep &+ 1, lightStepX: lightStepX, gradients: gradients, skinWidth: setup.skinWidth,
            rowWidth: rowWidth)
        while height > 0 && written < packages.count {
            packages[written] = package
            written += 1
            let steps = stepper.step() ? extra : base
            package.destination += steps.destination
            package.count &+= steps.count
            package.texel += steps.texel
            package.sFraction &+= steps.sFraction
            package.texel += Int(package.sFraction >> 16)
            package.sFraction &= 0xFFFF
            package.tFraction &+= steps.tFraction
            if package.tFraction & 0x10000 != 0 {
                package.texel += Int(setup.skinWidth)
                package.tFraction &= 0xFFFF
            }
            package.light &+= steps.light
            package.depth &+= steps.depth
            height -= 1
        }
    }

    /// Draws the rows in the packages by walking the right edge, until the end marker.
    ///
    /// This follows WinQuake's `D_PolysetDrawSpans8` (`d_polyse.c`). Each row's width is the right edge's
    /// running column (``spanCount``) minus the package's ``AliasSpanPackage/count``. A row that is empty or
    /// lies off the screen is skipped; the others go to `target` as an ``AliasSpanRun``, which depth tests
    /// each pixel.
    ///
    /// - Parameters:
    ///   - start: The index of the first package to draw.
    ///   - setup: The skin and shading values of the model the triangle belongs to.
    ///   - target: The target that receives each row.
    mutating func drawPackages<Target: AliasDrawTarget>(
        from start: Int, setup: AliasDrawSetup, into target: inout Target
    ) {
        var index = start
        let pixelCount = target.pixelCount
        repeat {
            let package = packages[index]
            let count = spanCount &- package.count
            spanCount &+= stepper.step() ? countExtraStep : stepper.baseStep
            if count > 0, package.destination >= 0, package.destination + Int(count) <= pixelCount {
                target.drawAliasSpan(run(package, count: Int(count)), setup: setup)
            }
            index += 1
        } while index < packages.count && packages[index].count != Self.endMarker
    }

    /// Returns a package's row joined with the triangle's steps across, ready to draw.
    ///
    /// - Parameters:
    ///   - package: The row's first pixel and the values there.
    ///   - count: The number of pixels in the row.
    /// - Returns: The row as an ``AliasSpanRun``, which ``AliasSpanRun/draw(setup:into:)`` draws.
    private func run(_ package: AliasSpanPackage, count: Int) -> AliasSpanRun {
        AliasSpanRun(
            destination: package.destination, count: count, texel: package.texel, sFraction: package.sFraction,
            tFraction: package.tFraction, light: package.light, depth: package.depth, depthStep: gradients.depthX,
            lightStep: gradients.lightX, texelStep: gradients.texelStepX, sFractionStep: gradients.sFractionX,
            tFractionStep: gradients.tFractionX)
    }
}
