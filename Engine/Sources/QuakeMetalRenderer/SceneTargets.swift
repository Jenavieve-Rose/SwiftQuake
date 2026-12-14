// SPDX-License-Identifier: GPL-2.0-or-later
import Metal

/// The textures one frame is drawn into: the 3D view's palette indices, object IDs and depth, and the
/// finished screen of indices that the presentation pass shows.
///
/// They live on the GPU only and are rebuilt when the render size changes. A frame in flight keeps the
/// textures it drew into, and their residency set, alive itself, so a resize never frees them early.
///
/// The 3D view is drawn into ``index``, ``object`` and ``depth``. When ``isReadable`` is true, the compose
/// pass then writes ``screen`` and ``veil``. The renderer keeps one value and replaces it when
/// ``matches(width:height:isReadable:)`` says it no longer fits.
///
/// ```swift
/// let targets = try SceneTargets(device: device, width: 640, height: 400, isReadable: false)
/// let pass = targets.scenePass(clearColor: 0)
/// ```
struct SceneTargets {
    /// The width of every target, in render pixels.
    let width: Int

    /// The height of every target, in render pixels.
    let height: Int

    /// The 3D view's palette indices, in ``TargetFormat/index``.
    let index: any MTLTexture

    /// The ID of the object that drew each pixel, in ``TargetFormat/object``.
    ///
    /// In memoryless storage, so it lives only in tile memory, unless ``isReadable`` is true.
    let object: any MTLTexture

    /// The scene's depth buffer, in ``TargetFormat/depth``.
    ///
    /// In memoryless storage, so it lives only in tile memory, unless ``isReadable`` is true.
    let depth: any MTLTexture

    /// The view under the 2D layer, warped if under water: what reaches the window.
    let screen: (any MTLTexture)?
    /// A see-through 2D pixel over the screen: 0 for none, else 1 plus its palette index.
    let veil: (any MTLTexture)?
    /// A Boolean value that indicates whether the targets can be read back.
    ///
    /// Otherwise object IDs and depth live only in tile memory while the scene is drawn, and the 2D layer is
    /// laid over the view as it is shown, without `screen` and `veil`.
    let isReadable: Bool

    /// Keeps the targets resident while command buffers use them.
    let residency: ResidencyGroup

    /// Creates the targets.
    ///
    /// A width or height below 1 is made 1 pixel.
    ///
    /// - Parameters:
    ///   - device: The device that makes the textures.
    ///   - width: The width in render pixels.
    ///   - height: The height in render pixels.
    ///   - isReadable: Whether to keep the object and depth textures and make ``screen`` and ``veil``.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when a texture or the residency set can't be made.
    init(device: any MTLDevice, width: Int, height: Int, isReadable: Bool) throws(MetalRendererError) {
        self.isReadable = isReadable
        self.width = width
        self.height = height
        let readable: MTLTextureUsage = [.renderTarget, .shaderRead]
        index = try Self.texture(device, TargetFormat.index, width, height, usage: readable, label: "Scene indices")
        object = try Self.texture(
            device, TargetFormat.object, width, height, usage: .renderTarget, label: "Objects", isStored: isReadable)
        depth = try Self.texture(
            device, TargetFormat.depth, width, height, usage: .renderTarget, label: "Depth", isStored: isReadable)
        if isReadable {
            screen = try Self.texture(device, TargetFormat.index, width, height, usage: readable, label: "Screen")
            veil = try Self.texture(device, TargetFormat.veil, width, height, usage: readable, label: "Veil")
        } else {
            screen = nil
            veil = nil
        }
        residency = try ResidencyGroup(device: device, label: "Scene targets")
        residency.add(isReadable ? [index, object, depth] + [screen, veil].compactMap { $0 } : [index])
    }

    /// What a frame drawing into these targets keeps alive until it completes.
    var resources: [AnyObject] { [index, object, depth, residency] + [screen, veil].compactMap { $0 } }

    /// Returns `true` if these targets have the given size and readability; otherwise, `false`.
    ///
    /// - Parameters:
    ///   - width: The render width in pixels.
    ///   - height: The render height in pixels.
    ///   - isReadable: Whether the frame needs readable targets.
    /// - Returns: Whether the targets can be reused as they are.
    func matches(width: Int, height: Int, isReadable: Bool) -> Bool {
        self.width == width && self.height == height && self.isReadable == isReadable
    }

    /// Returns the scene pass: indices cleared to the clear colour, no object, depth at the far plane.
    ///
    /// The index texture is always stored. The object and depth textures are stored only when
    /// ``isReadable`` is true; otherwise they are discarded when the pass ends.
    ///
    /// - Parameter clearColor: The palette index every pixel starts as.
    /// - Returns: A new pass descriptor for ``index``, ``object`` and ``depth``.
    func scenePass(clearColor: UInt8) -> MTL4RenderPassDescriptor {
        let pass = MTL4RenderPassDescriptor()
        pass.colorAttachments[0].texture = index
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: Double(clearColor), green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[1].texture = object
        pass.colorAttachments[1].loadAction = .clear
        pass.colorAttachments[1].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[1].storeAction = isReadable ? .store : .dontCare
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = isReadable ? .store : .dontCare
        return pass
    }

    /// Returns the compose pass, which writes every pixel of the screen, so nothing is loaded.
    ///
    /// Only call it when ``isReadable`` is true, because ``screen`` and ``veil`` exist only then.
    ///
    /// - Returns: A new pass descriptor for ``screen`` and ``veil``, both stored.
    func composePass() -> MTL4RenderPassDescriptor {
        let pass = MTL4RenderPassDescriptor()
        pass.colorAttachments[0].texture = screen
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[1].texture = veil
        pass.colorAttachments[1].loadAction = .dontCare
        pass.colorAttachments[1].storeAction = .store
        return pass
    }

    /// Returns a new 2D texture to draw into.
    ///
    /// - Parameters:
    ///   - device: The device that makes the texture.
    ///   - format: The pixel format.
    ///   - width: The width in pixels; a value below 1 is made 1.
    ///   - height: The height in pixels; a value below 1 is made 1.
    ///   - usage: How the texture is used.
    ///   - label: The texture's debug label.
    ///   - isStored: Whether the texture is in private storage; if `false`, it is memoryless.
    /// - Returns: The labelled texture.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when the device can't make the texture.
    private static func texture(
        _ device: any MTLDevice, _ format: MTLPixelFormat, _ width: Int, _ height: Int, usage: MTLTextureUsage,
        label: String, isStored: Bool = true
    ) throws(MetalRendererError) -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: max(width, 1), height: max(height, 1), mipmapped: false)
        descriptor.storageMode = isStored ? .private : .memoryless
        descriptor.usage = usage
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw .unavailable("a \(width) by \(height) \(label.lowercased()) texture")
        }
        texture.label = label
        return texture
    }
}
