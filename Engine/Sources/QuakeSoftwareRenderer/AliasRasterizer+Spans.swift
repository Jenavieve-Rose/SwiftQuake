// SPDX-License-Identifier: GPL-2.0-or-later
// Gradients, edge tables and the span loops follow id Software's WinQuake d_polyse.c (edgetables,
// D_PolysetSetEdgeTable, D_PolysetCalcGradients, D_PolysetScanLeftEdge, D_PolysetDrawSpans8), the portable
// C versions rather than the x86 ones.
import QuakeFoundation

/// Which corners start, bend and end the left and right edges of a triangle (`edgetable`).
struct AliasEdgeTable {
    let leftEdgeCount: Int
    let left: [3 of Int]
    let rightEdgeCount: Int
    let right: [3 of Int]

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

    /// D_PolysetSetEdgeTable: chosen from how the three rows compare.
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

/// D_PolysetCalcGradients: how s, t, light and inverse depth change per pixel across and per row down.
struct AliasGradients {
    var lightX: Int32 = 0
    var lightY: Int32 = 0
    var sX: Int32 = 0
    var sY: Int32 = 0
    var tX: Int32 = 0
    var tY: Int32 = 0
    var depthX: Int32 = 0
    var depthY: Int32 = 0
    var sFractionX: Int32 = 0
    var tFractionX: Int32 = 0
    /// Whole texels to advance per pixel.
    var texelStepX = 0

    init() {}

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
private struct LeftEdgeSteps {
    var destination = 0
    var count: Int32 = 0
    var texel = 0
    var sFraction: Int32 = 0
    var tFraction: Int32 = 0
    var light: Int32 = 0
    var depth: Int32 = 0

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
    /// One left edge (or its lower part): a package per row with the span's start and its interpolants.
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

    /// D_PolysetDrawSpans8: each package's row from the left edge to the right edge, depth tested.
    mutating func drawPackages(from start: Int, setup: AliasDrawSetup, into framebuffer: inout IndexedFramebuffer) {
        var index = start
        let pixelCount = framebuffer.pixels.count
        repeat {
            let package = packages[index]
            let count = spanCount &- package.count
            spanCount &+= stepper.step() ? countExtraStep : stepper.baseStep
            if count > 0, package.destination >= 0, package.destination + Int(count) <= pixelCount {
                drawSpan(package, count: Int(count), setup: setup, into: &framebuffer)
            }
            index += 1
        } while index < packages.count && packages[index].count != Self.endMarker
    }

    @inline(__always)
    private func drawSpan(
        _ package: AliasSpanPackage, count: Int, setup: AliasDrawSetup, into framebuffer: inout IndexedFramebuffer
    ) {
        var texel = package.texel
        var sFraction = package.sFraction
        var tFraction = package.tFraction
        var light = package.light
        var depth = package.depth
        let skinCount = setup.skin.count
        for destination in package.destination..<(package.destination + count) {
            if (depth >> 16) >= Int32(framebuffer.depth[destination]) {
                let source = texel >= 0 && texel < skinCount ? Int(setup.skin[texel]) : 0
                framebuffer.pixels[destination] = setup.colormap[source + Int(light & 0xFF00)]
                framebuffer.depth[destination] = Int16(truncatingIfNeeded: depth >> 16)
            }
            depth &+= gradients.depthX
            light &+= gradients.lightX
            texel += gradients.texelStepX
            sFraction &+= gradients.sFractionX
            texel += Int(sFraction >> 16)
            sFraction &= 0xFFFF
            tFraction &+= gradients.tFractionX
            if tFraction & 0x10000 != 0 {
                texel += Int(setup.skinWidth)
                tFraction &= 0xFFFF
            }
        }
    }
}
