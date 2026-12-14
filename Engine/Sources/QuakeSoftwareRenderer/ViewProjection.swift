// SPDX-License-Identifier: GPL-2.0-or-later
// The view rectangle and projection constants follow id Software's WinQuake r_main.c (R_SetVrect,
// R_ViewChanged), screen.c (SCR_CalcRefdef), d_init.c (D_ViewChanged) and vid_null.c (vid.aspect).
// Every literal keeps the precision of its C counterpart: a `0.5` there is a double.
import Foundation
import QuakeFoundation

/// A rectangle of whole pixels (`vrect_t`).
///
/// The origin is the rectangle's top-left pixel, and `y` grows downwards, as in the screen's rows. The
/// renderer uses it for the 3D view inside the screen (``ViewProjection/rect``), for the part of a picture
/// to copy, and for the area of a window an image fills. The rectangle covers the pixels from `x` up to,
/// but not including, ``right``, and from `y` up to, but not including, ``bottom``.
///
/// ```swift
/// let view = PixelRect(x: 0, y: 0, width: 320, height: 176)
/// let edge = view.right  // 320, the first column outside the view.
/// ```
public struct PixelRect: Sendable, Equatable {
    /// The column of the rectangle's left edge, in pixels from the left of the screen.
    public var x: Int

    /// The row of the rectangle's top edge, in pixels from the top of the screen.
    public var y: Int

    /// The rectangle's width in pixels.
    public var width: Int

    /// The rectangle's height in pixels.
    public var height: Int

    /// Creates a rectangle of `width` by `height` pixels with its top-left pixel at `x`, `y`.
    ///
    /// ```swift
    /// let strip = PixelRect(x: 96, y: 0, width: 96, height: 10)
    /// ```
    ///
    /// - Parameters:
    ///   - x: The column of the left edge.
    ///   - y: The row of the top edge.
    ///   - width: The width in pixels.
    ///   - height: The height in pixels.
    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// The column just past the rectangle's right edge: `x + width`.
    public var right: Int { x + width }

    /// The row just past the rectangle's bottom edge: `y + height`.
    public var bottom: Int { y + height }
}

/// The 3D view's place on screen and the constants that project camera space onto it (`r_refdef` plus the
/// r_main.c globals `xcenter`, `xscale`, `screenedge`…).
///
/// The software renderer makes a new value each frame (see `SoftwareRenderer.setUpFrame`), from the player's
/// view size and field of view, whether the intermission is showing, and the screen's shape. Everything in it
/// is derived from those inputs and never changes afterwards. ``rect`` is where the view sits in the screen.
/// The scales and centres (``xScale``, ``yScale``, ``xCenter``, ``yCenter``) turn a point in camera space
/// into a screen column and row; the limits clamp the result to the rectangle; ``screenEdges`` are the
/// frustum planes used to clip; and the alias and particle values tune those two drawers to the view's size.
///
/// ```swift
/// let projection = ViewProjection(viewSize: 100, fieldOfView: 90, intermission: false)
/// let column = projection.xCenter + projection.xScale * (point.x / point.z)
/// let row = projection.yCenter - projection.yScale * (point.y / point.z)
/// ```
package struct ViewProjection: Sendable {
    /// The width of the screen WinQuake renders, in pixels.
    package static let screenWidth = 320

    /// The height of the screen WinQuake renders, in pixels.
    package static let screenHeight = 200

    /// The rows the status bar takes when it has no inventory row above it (`sb_lines`).
    package static let statusBarLines = 24

    /// The rows the status bar takes with the inventory row above it (`sb_lines`): 24 + 16 + 8.
    package static let statusBarWithInventoryLines = 24 + 16 + 8

    /// The thinnest view the status bar's icons allow, in pixels.
    package static let minimumViewWidth = 96

    /// The 3D view's rectangle inside the screen, in pixels.
    ///
    /// ``viewRect(viewSize:lineAdjust:intermission:screen:)`` chooses it. Its width is a multiple of 8
    /// and its height is even.
    package let rect: PixelRect

    /// The whole screen the view sits in (`vid`).
    package let screen: ScreenGeometry

    /// Rows at the bottom of the screen kept for the status bar (`sb_lines`).
    package let statusBarLineCount: Int

    /// The width of the view at a camera-space depth of 1: twice the tangent of half the field of view
    /// (`r_refdef.horizontalFieldOfView`).
    ///
    /// It is the length of the view's top edge on the plane `z = 1`, so ``xScale`` is the view's width in
    /// pixels divided by it.
    package let horizontalFieldOfView: Float

    /// The horizontal field of view, in degrees, that the caller asked for (`r_refdef.fov_x`).
    package let fieldOfViewX: Float

    /// How much taller than wide a pixel shows (`vid.aspect`), copied from ``screen``.
    ///
    /// It is 1.2 for the classic 320 by 200 screen.
    package let pixelAspect: Float

    /// The screen column of the view's centre, in pixels (`xcenter`).
    ///
    /// It sits half a pixel before the middle of the rectangle, as in WinQuake.
    package let xCenter: Float

    /// The screen row of the view's centre, in pixels (`ycenter`).
    package let yCenter: Float

    /// The pixels across the view for each unit of `x / z` in camera space (`xscale`).
    package let xScale: Float

    /// The pixels down the view for each unit of `y / z` in camera space (`yscale`): ``xScale`` times
    /// ``pixelAspect``.
    package let yScale: Float

    /// One over ``xScale`` (`xscaleinv`).
    package let xScaleInverse: Float

    /// One over ``yScale`` (`yscaleinv`).
    package let yScaleInverse: Float

    /// The horizontal scale for a view six pixels narrower (`xscaleshrink`).
    ///
    /// It is the view's width less 6 pixels, divided by ``horizontalFieldOfView``.
    package let xScaleShrink: Float

    /// The vertical counterpart of ``xScaleShrink`` (`yscaleshrink`): it times ``pixelAspect``.
    package let yScaleShrink: Float

    /// The leftmost column a projected vertex may have, half a pixel before the rectangle's left edge.
    package let leftLimit: Float

    /// The rightmost column a projected vertex may have, half a pixel before the rectangle's right edge.
    package let rightLimit: Float

    /// The topmost row a projected vertex may have, half a pixel before the rectangle's top edge.
    package let topLimit: Float

    /// The bottommost row a projected vertex may have, half a pixel before the rectangle's bottom edge.
    package let bottomLimit: Float

    /// ``leftLimit`` in 12.20 fixed point: the left column shifted up 20 bits, plus 2^19 - 1.
    package let leftLimitFixed: Int32

    /// ``rightLimit`` in 12.20 fixed point: the right column shifted up 20 bits, plus 2^19 - 1.
    package let rightLimitFixed: Int32

    /// The normals of the frustum's four sides in camera space, in the order left, right, top, bottom
    /// (`screenedge`).
    ///
    /// Each has a `z` component that is positive before the vector is normalized, and the `x` or `y`
    /// component that gives the side's slope.
    package let screenEdges: [4 of SIMD3<Float>]

    /// The distance at which alias models switch to the recursive triangle drawer (`r_aliastransition`).
    ///
    /// It is ``aliasTransitionBase`` scaled to the view's size and field of view.
    package let aliasTransition: Float

    /// The extra distance allowed before an alias model's triangles are subdivided (`r_resfudge`).
    ///
    /// It is ``aliasTransitionAdjust`` scaled the same way as ``aliasTransition``.
    package let aliasResolutionFudge: Float

    /// The larger of ``xScale`` and ``yScale`` (`scale_for_mip`), used to choose a surface's mip level.
    package let scaleForMip: Float

    /// The fewest pixels a particle may cover across (`d_pix_min`): the view's width over 320, at least 1.
    package let particleMinimumSize: Int32

    /// The most pixels a particle may cover across (`d_pix_max`): the view's width over 80, rounded, at
    /// least 1.
    package let particleMaximumSize: Int32

    /// The shift that turns a particle's inverse depth into its size in pixels (`d_pix_shift`).
    package let particleSizeShift: Int32

    /// The column a particle's origin must not pass, in pixels: the rectangle's right edge less
    /// ``particleMaximumSize`` (`d_vrectright_particle`).
    package let particleRight: Int

    /// The row a particle's origin must not pass, in pixels: the rectangle's bottom edge less
    /// ``particleMaximumSize`` (`d_vrectbottom_particle`).
    package let particleBottom: Int

    /// Returns the rows the status bar takes for a view size (`sb_lines`), as `SCR_CalcRefdef` chooses them.
    ///
    /// A view size of 120 or more has no status bar, 110 or more has the bar alone, and anything smaller
    /// also has the inventory row. The intermission counts as 120.
    ///
    /// ```swift
    /// let lines = ViewProjection.statusBarLines(viewSize: 100, intermission: false)  // 48
    /// ```
    ///
    /// - Parameters:
    ///   - viewSize: The player's view size setting, where 100 fills the screen's height above the bar.
    ///   - intermission: Whether the intermission is showing.
    /// - Returns: The number of rows kept for the status bar: 0, ``statusBarLines`` or
    ///   ``statusBarWithInventoryLines``.
    package static func statusBarLines(viewSize: Float, intermission: Bool) -> Int {
        let size = intermission ? 120 : viewSize
        if size >= 120 { return 0 }
        if size >= 110 { return statusBarLines }
        return statusBarWithInventoryLines
    }

    /// Returns the view rectangle inside the full screen, leaving `lineAdjust` rows for the status bar.
    ///
    /// This is `R_SetVrect` (`r_main.c`). The view size is a percentage of the screen's width, capped at
    /// 100 and never below ``minimumViewWidth`` pixels; the width is rounded down to a multiple of 8 and the
    /// height down to an even number, and the height can't exceed the rows above the status bar. The result
    /// is centred in the screen's width and in the rows above the bar. The intermission ignores both the
    /// view size and the status bar and fills the screen.
    ///
    /// ```swift
    /// let rect = ViewProjection.viewRect(viewSize: 100, lineAdjust: 48, intermission: false)
    /// // x: 0, y: 0, width: 320, height: 152
    /// ```
    ///
    /// - Parameters:
    ///   - viewSize: The player's view size setting; 100 is the full width.
    ///   - lineAdjust: The rows at the bottom of the screen kept for the status bar.
    ///   - intermission: Whether the intermission is showing.
    ///   - screen: The screen the view sits in.
    /// - Returns: The view's rectangle, in pixels from the screen's top-left.
    package static func viewRect(
        viewSize: Float, lineAdjust: Int, intermission: Bool, screen: ScreenGeometry = .classic
    ) -> PixelRect {
        let screenWidth = screen.width
        let screenHeight = screen.height
        var size = viewSize > 100 ? 100 : viewSize
        var adjust = lineAdjust
        if intermission {
            size = 100
            adjust = 0
        }
        size /= 100
        let available = screenHeight - adjust
        var width = Int(Int32(saturating: Float(screenWidth) * size))
        if width < minimumViewWidth {
            size = Float(Double(minimumViewWidth) / Double(screenWidth))
            width = minimumViewWidth
        }
        width &= ~7
        var height = Int(Int32(saturating: Float(screenHeight) * size))
        height = min(height, available)
        height &= ~1
        return PixelRect(x: (screenWidth - width) / 2, y: (available - height) / 2, width: width, height: height)
    }

    /// Creates the projection for a view size and horizontal field of view.
    ///
    /// This is `R_ViewChanged` (`r_main.c`) and `D_ViewChanged` (`d_modech.c`) run together: it chooses
    /// the view rectangle, then derives every scale, limit, frustum edge and particle limit from it.
    ///
    /// ```swift
    /// let projection = ViewProjection(viewSize: 100, fieldOfView: 90, intermission: false)
    /// ```
    ///
    /// - Parameters:
    ///   - viewSize: The player's view size setting; 100 is the full width.
    ///   - fieldOfView: The horizontal field of view, in degrees.
    ///   - intermission: Whether the intermission is showing.
    ///   - screen: The screen the view sits in. The default is WinQuake's 320 by 200.
    ///   - statusBarLines: The rows at the bottom of the screen to keep for the status bar, or `nil` to use
    ///     ``statusBarLines(viewSize:intermission:)``. A caller that scales the status bar passes more rows.
    package init(
        viewSize: Float, fieldOfView: Float, intermission: Bool, screen: ScreenGeometry = .classic,
        statusBarLines: Int? = nil
    ) {
        let lines = statusBarLines ?? Self.statusBarLines(viewSize: viewSize, intermission: intermission)
        let rect = Self.viewRect(viewSize: viewSize, lineAdjust: lines, intermission: intermission, screen: screen)
        self.screen = screen
        self.rect = rect
        statusBarLineCount = lines
        fieldOfViewX = fieldOfView
        let fov = Float(2.0 * Foundation.tan(Double(fieldOfView / 360) * Double.pi))
        horizontalFieldOfView = fov
        leftLimit = Float(Double(Float(rect.x)) - 0.5)
        rightLimit = Float(Double(Float(rect.right)) - 0.5)
        topLimit = Float(Double(Float(rect.y)) - 0.5)
        bottomLimit = Float(Double(Float(rect.bottom)) - 0.5)
        leftLimitFixed = (Int32(rect.x) << 20) + (1 << 19) - 1
        rightLimitFixed = (Int32(rect.right) << 20) + (1 << 19) - 1
        let aspect = screen.pixelAspect
        pixelAspect = aspect
        let width = Float(rect.width)
        let height = Float(rect.height)
        let verticalFieldOfView = fov / (width * aspect / height)
        xCenter = Float(Double(width) * 0.5 + Double(rect.x) - 0.5)
        yCenter = Float(Double(height) * 0.5 + Double(rect.y) - 0.5)
        xScale = width / fov
        xScaleInverse = Float(1.0 / Double(xScale))
        yScale = xScale * aspect
        yScaleInverse = Float(1.0 / Double(yScale))
        xScaleShrink = Float(rect.width - 6) / fov
        yScaleShrink = xScaleShrink * aspect
        screenEdges = Self.screenEdges(horizontal: fov, vertical: verticalFieldOfView)
        let resolutionScale =
            (Double(rect.width * rect.height) / (320.0 * 152.0)).squareRoot() * (2.0 / Double(fov))
        aliasTransition = Float(Double(Self.aliasTransitionBase) * resolutionScale)
        aliasResolutionFudge = Float(Double(Self.aliasTransitionAdjust) * resolutionScale)
        scaleForMip = max(xScale, yScale)
        particleMinimumSize = max(1, Int32(rect.width / 320))
        particleMaximumSize = max(1, Int32(saturating: Double(Float(rect.width)) / (320.0 / 4.0) + 0.5))
        particleSizeShift = 8 - Int32(saturating: Double(Float(rect.width)) / 320.0 + 0.5)
        particleRight = rect.right - Int(particleMaximumSize)
        particleBottom = rect.bottom - Int(particleMaximumSize)
    }

    /// The default of the `r_aliastransbase` console variable, which sets ``aliasTransition``.
    package static let aliasTransitionBase: Float = 200

    /// The default of the `r_aliastransadj` console variable, which sets ``aliasResolutionFudge``.
    package static let aliasTransitionAdjust: Float = 100

    /// Returns the four frustum edge normals, as `screenedge` in `R_ViewChanged` builds them.
    ///
    /// Each edge's normal has its `z` set to 1 and its `x` or `y` set from the field of view, with the
    /// origin at the middle of the view, and is then normalized (`VectorNormalize`).
    ///
    /// - Parameters:
    ///   - horizontal: The width of the view at a depth of 1 (``horizontalFieldOfView``).
    ///   - vertical: The height of the view at a depth of 1.
    /// - Returns: The normals of the left, right, top and bottom edges, in that order.
    private static func screenEdges(horizontal: Float, vertical: Float) -> [4 of SIMD3<Float>] {
        let origin: Float = 0.5
        let left = SIMD3<Float>(Float(-1.0 / Double(origin * horizontal)), 0, 1)
        let right = SIMD3<Float>(Float(1.0 / ((1.0 - Double(origin)) * Double(horizontal))), 0, 1)
        let top = SIMD3<Float>(0, Float(-1.0 / Double(origin * vertical)), 1)
        let bottom = SIMD3<Float>(0, Float(1.0 / ((1.0 - Double(origin)) * Double(vertical))), 1)
        return [CMath.normalized(left), CMath.normalized(right), CMath.normalized(top), CMath.normalized(bottom)]
    }
}
