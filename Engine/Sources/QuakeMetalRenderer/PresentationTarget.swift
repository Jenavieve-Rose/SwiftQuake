// SPDX-License-Identifier: GPL-2.0-or-later
import Metal
import QuakeSoftwareRenderer
import QuartzCore

/// Where a finished frame is shown: a window's layer or an offscreen texture.
///
/// The renderer asks for the texture only after the 3D view and 2D layer are encoded (late acquisition),
/// so a drawable is held for as short a time as possible.
@MainActor
public protocol PresentationTarget: AnyObject {
    /// The drawable's size and where the 4:3 image sits inside it.
    var layout: PresentationLayout { get }
    /// The texture to draw into this frame, or nil when none is available (the frame is then skipped).
    func nextTexture() -> (any MTLTexture)?
    /// The drawable behind the texture `nextTexture` returned, handed over to be shown once the frame
    /// completes; nil when there is none to show (an offscreen target, or no texture this frame).
    func takeDrawable() -> (any MTLDrawable)?
    /// Keeps the target's textures resident for the command buffers that draw into them.
    var residencySet: any MTLResidencySet { get }
}

/// A `CAMetalLayer`, as a game view hosts one. The layout follows the layer's bounds and scale.
@MainActor
public final class LayerPresentationTarget: PresentationTarget {
    public let layer: CAMetalLayer
    /// How the screen fits the layer: the app scales the software renderer by whole numbers.
    public var scaling: PresentationLayout.Scaling = .aspectCorrect
    /// The screen being shown: the software renderer's video mode.
    public var screen = ScreenGeometry.classic
    private var drawable: (any CAMetalDrawable)?

    public init(layer: CAMetalLayer) {
        self.layer = layer
        layer.pixelFormat = TargetFormat.presentation
        layer.framebufferOnly = true
    }

    public var layout: PresentationLayout {
        PresentationLayout(
            pointWidth: layer.bounds.width, pointHeight: layer.bounds.height, backingScale: layer.contentsScale,
            scaling: scaling, screen: screen)
    }

    public func nextTexture() -> (any MTLTexture)? {
        let size = layout
        let wanted = CGSize(width: size.drawableWidth, height: size.drawableHeight)
        if layer.drawableSize != wanted { layer.drawableSize = wanted }
        drawable = layer.nextDrawable()
        return drawable?.texture
    }

    public func takeDrawable() -> (any MTLDrawable)? {
        defer { drawable = nil }
        return drawable
    }

    public var residencySet: any MTLResidencySet { layer.residencySet }
}

/// A texture of fixed size the CPU can read back: for tests, captures and tools.
@MainActor
public final class OffscreenPresentationTarget: PresentationTarget {
    public let texture: any MTLTexture
    public let layout: PresentationLayout
    private let residency: ResidencyGroup

    public init(
        device: any MTLDevice, width: Int, height: Int, scaling: PresentationLayout.Scaling = .aspectCorrect
    ) throws(MetalRendererError) {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: TargetFormat.presentation, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw .unavailable("a \(width) by \(height) offscreen target")
        }
        texture.label = "Offscreen target"
        self.texture = texture
        residency = try ResidencyGroup(device: device, label: "Offscreen target")
        residency.add([texture])
        layout = PresentationLayout(
            pointWidth: Double(width), pointHeight: Double(height), backingScale: 1, scaling: scaling)
    }

    public func nextTexture() -> (any MTLTexture)? { texture }

    public func takeDrawable() -> (any MTLDrawable)? { nil }

    public var residencySet: any MTLResidencySet { residency.prepared }

    /// The target's pixels as BGRA words, row after row. Read after the frame has completed.
    public func pixels() -> [UInt32] {
        var pixels = [UInt32](repeating: 0, count: texture.width * texture.height)
        pixels.withUnsafeMutableBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            texture.getBytes(
                base, bytesPerRow: texture.width * 4,
                from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        }
        return pixels
    }
}
