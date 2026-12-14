// SPDX-License-Identifier: GPL-2.0-or-later
import Metal
import QuakeSoftwareRenderer
import QuartzCore

/// A type that receives a finished frame: a window's layer or an offscreen texture.
///
/// The renderer asks for the texture only after the 3D view and 2D layer are encoded (late acquisition),
/// so a drawable is held for as short a time as possible. A frame calls ``nextTexture()`` once, draws into
/// the texture it returns, then calls ``takeDrawable()`` to hand the drawable to the command buffer for
/// presenting. ``residencySet`` is added to the command buffers that draw into the texture.
///
/// ``LayerPresentationTarget`` shows frames in a window; ``OffscreenPresentationTarget`` keeps them in a
/// texture the CPU can read.
@MainActor
public protocol PresentationTarget: AnyObject {
    /// The drawable's size and where the 4:3 image sits inside it.
    var layout: PresentationLayout { get }
    /// Returns the texture to draw into this frame, or `nil` when none is available.
    ///
    /// Without a texture, the frame is skipped.
    ///
    /// - Returns: The texture to draw the finished frame into, or `nil` when the target has none this frame.
    func nextTexture() -> (any MTLTexture)?
    /// Hands over the drawable behind the texture that ``nextTexture()`` returned, to be shown once the frame
    /// completes.
    ///
    /// There is none to show for an offscreen target, or when there was no texture this frame.
    ///
    /// - Returns: The drawable to present when the frame's command buffer completes, or `nil` when there is
    ///   nothing to show.
    func takeDrawable() -> (any MTLDrawable)?
    /// Keeps the target's textures resident for the command buffers that draw into them.
    var residencySet: any MTLResidencySet { get }
}

/// A presentation target that shows frames in a `CAMetalLayer`, as a game view hosts one.
///
/// The target sets the layer's pixel format to ``TargetFormat/presentation`` and makes it frame-buffer only.
/// Its ``layout`` follows the layer's bounds and scale, and each ``nextTexture()`` resizes the layer's
/// drawable to match, so the app only has to change ``scaling`` or ``screen`` when the player does.
///
/// ```swift
/// private lazy var target = LayerPresentationTarget(layer: metalLayer)
/// target.scaling = .aspectCorrect
/// ```
@MainActor
public final class LayerPresentationTarget: PresentationTarget {
    /// The layer the frames are shown in.
    public let layer: CAMetalLayer

    /// How the screen fits the layer: the app scales the software renderer by whole numbers.
    public var scaling: PresentationLayout.Scaling = .aspectCorrect
    /// The screen being shown: the software renderer's video mode.
    public var screen = ScreenGeometry.classic

    /// The drawable ``nextTexture()`` acquired, until ``takeDrawable()`` hands it over.
    private var drawable: (any CAMetalDrawable)?

    /// Creates a target that shows frames in `layer`.
    ///
    /// The layer's pixel format and frame-buffer-only setting are changed to suit presenting.
    ///
    /// - Parameter layer: The layer of the game view.
    public init(layer: CAMetalLayer) {
        self.layer = layer
        layer.pixelFormat = TargetFormat.presentation
        layer.framebufferOnly = true
    }

    /// The layer's size and where the image sits inside it, from its bounds, scale, ``scaling`` and ``screen``.
    public var layout: PresentationLayout {
        PresentationLayout(
            pointWidth: layer.bounds.width, pointHeight: layer.bounds.height, backingScale: layer.contentsScale,
            scaling: scaling, screen: screen)
    }

    /// Acquires the layer's next drawable, after resizing the layer to the size ``layout`` wants.
    ///
    /// The drawable stays held until ``takeDrawable()``.
    ///
    /// - Returns: The drawable's texture, or `nil` when the layer has no drawable to give.
    public func nextTexture() -> (any MTLTexture)? {
        let size = layout
        let wanted = CGSize(width: size.drawableWidth, height: size.drawableHeight)
        if layer.drawableSize != wanted { layer.drawableSize = wanted }
        drawable = layer.nextDrawable()
        return drawable?.texture
    }

    /// Hands over the drawable ``nextTexture()`` acquired, and forgets it.
    ///
    /// - Returns: The drawable to present, or `nil` when ``nextTexture()`` found none.
    public func takeDrawable() -> (any MTLDrawable)? {
        defer { drawable = nil }
        return drawable
    }

    /// The layer's own residency set, which keeps its drawables resident.
    public var residencySet: any MTLResidencySet { layer.residencySet }
}

/// A presentation target that draws into a texture of fixed size the CPU can read back.
///
/// Tests, captures and tools use it where there is no window. The texture is in shared storage, and frames
/// drawn into it are never presented, so ``takeDrawable()`` always returns `nil`. Read the result with
/// ``pixels()`` once the frame has completed.
///
/// ```swift
/// let target = try OffscreenPresentationTarget(device: renderer.device, width: 320, height: 240)
/// // Render a frame to `target`, then wait for the GPU to finish it.
/// let pixels = target.pixels()
/// ```
@MainActor
public final class OffscreenPresentationTarget: PresentationTarget {
    /// The texture frames are drawn into: BGRA, shared storage, `width` by `height` pixels.
    public let texture: any MTLTexture

    /// The target's size and where the 4:3 image sits inside it; the backing scale is 1.
    public let layout: PresentationLayout

    /// Keeps ``texture`` resident while command buffers draw into it.
    private let residency: ResidencyGroup

    /// Creates a target backed by a new texture.
    ///
    /// - Parameters:
    ///   - device: The device that makes the texture.
    ///   - width: The texture's width in pixels.
    ///   - height: The texture's height in pixels.
    ///   - scaling: How the screen fits the texture. The default is `.aspectCorrect`.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when the device can't make the texture or its
    ///   residency set.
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

    /// Returns ``texture``, which is always available.
    ///
    /// - Returns: The target's texture.
    public func nextTexture() -> (any MTLTexture)? { texture }

    /// Returns `nil`, because an offscreen frame is never presented.
    ///
    /// - Returns: `nil`.
    public func takeDrawable() -> (any MTLDrawable)? { nil }

    /// A residency set holding ``texture``.
    public var residencySet: any MTLResidencySet { residency.prepared }

    /// Returns the target's pixels as BGRA words, row after row.
    ///
    /// Call this after the frame has completed on the GPU, as the tests do after `waitUntilIdle()`.
    ///
    /// - Returns: `width * height` words, the top row first. The blue component is in the low byte.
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
