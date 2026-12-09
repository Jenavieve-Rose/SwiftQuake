// SPDX-License-Identifier: GPL-2.0-or-later
// The view rectangle and projection constants follow id Software's WinQuake r_main.c (R_SetVrect,
// R_ViewChanged), screen.c (SCR_CalcRefdef), d_init.c (D_ViewChanged) and vid_null.c (vid.aspect).
// Every literal keeps the precision of its C counterpart: a `0.5` there is a double.
import Foundation
import QuakeFoundation

/// A rectangle of whole pixels (`vrect_t`).
public struct PixelRect: Sendable, Equatable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var right: Int { x + width }
    public var bottom: Int { y + height }
}

/// The 3D view's place on screen and the constants that project camera space onto it (`r_refdef` plus the
/// r_main.c globals `xcenter`, `xscale`, `screenedge`…).
package struct ViewProjection: Sendable {
    /// The screen WinQuake renders: 320 by 200.
    package static let screenWidth = 320
    package static let screenHeight = 200
    /// Status bar heights for `sb_lines`: the bar alone, and the bar with the inventory row.
    package static let statusBarLines = 24
    package static let statusBarWithInventoryLines = 24 + 16 + 8
    /// The thinnest view the icons allow.
    package static let minimumViewWidth = 96

    package let rect: PixelRect
    /// The whole screen the view sits in (`vid`).
    package let screen: ScreenGeometry
    /// Rows at the bottom of the screen kept for the status bar (`sb_lines`).
    package let statusBarLineCount: Int
    package let horizontalFieldOfView: Float
    package let fieldOfViewX: Float
    package let pixelAspect: Float
    package let xCenter: Float
    package let yCenter: Float
    package let xScale: Float
    package let yScale: Float
    package let xScaleInverse: Float
    package let yScaleInverse: Float
    package let xScaleShrink: Float
    package let yScaleShrink: Float
    /// Clamp limits for projected vertices, half a pixel outside the rectangle.
    package let leftLimit: Float
    package let rightLimit: Float
    package let topLimit: Float
    package let bottomLimit: Float
    /// The same horizontal limits in 12.20 fixed point.
    package let leftLimitFixed: Int32
    package let rightLimitFixed: Int32
    /// Normals of the four frustum sides in camera space: left, right, top, bottom.
    package let screenEdges: [4 of SIMD3<Float>]
    /// Distances at which alias models switch to the recursive triangle drawer.
    package let aliasTransition: Float
    package let aliasResolutionFudge: Float
    /// The largest of the two scales, for choosing a mip level.
    package let scaleForMip: Float
    /// Particle size limits (`d_pix_min`, `d_pix_max`, `d_pix_shift`) and the extents they may start in.
    package let particleMinimumSize: Int32
    package let particleMaximumSize: Int32
    package let particleSizeShift: Int32
    package let particleRight: Int
    package let particleBottom: Int

    /// `sb_lines` for a view size, as SCR_CalcRefdef chooses it.
    package static func statusBarLines(viewSize: Float, intermission: Bool) -> Int {
        let size = intermission ? 120 : viewSize
        if size >= 120 { return 0 }
        if size >= 110 { return statusBarLines }
        return statusBarWithInventoryLines
    }

    /// R_SetVrect: the view rectangle inside the full screen, leaving `lineAdjust` rows for the status bar.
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

    /// R_ViewChanged and D_ViewChanged for a view size and horizontal field of view.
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

    /// `r_aliastransbase` and `r_aliastransadj`, the console variables' defaults.
    package static let aliasTransitionBase: Float = 200
    package static let aliasTransitionAdjust: Float = 100

    // screenedge[] with xOrigin and yOrigin at the centre, then VectorNormalize.
    private static func screenEdges(horizontal: Float, vertical: Float) -> [4 of SIMD3<Float>] {
        let origin: Float = 0.5
        let left = SIMD3<Float>(Float(-1.0 / Double(origin * horizontal)), 0, 1)
        let right = SIMD3<Float>(Float(1.0 / ((1.0 - Double(origin)) * Double(horizontal))), 0, 1)
        let top = SIMD3<Float>(0, Float(-1.0 / Double(origin * vertical)), 1)
        let bottom = SIMD3<Float>(0, Float(1.0 / ((1.0 - Double(origin)) * Double(vertical))), 1)
        return [CMath.normalized(left), CMath.normalized(right), CMath.normalized(top), CMath.normalized(bottom)]
    }
}
