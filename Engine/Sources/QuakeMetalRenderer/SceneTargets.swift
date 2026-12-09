// SPDX-License-Identifier: GPL-2.0-or-later
import Metal

/// The textures one frame is drawn into: the 3D view's palette indices, object IDs and depth, and the
/// finished screen of indices that the presentation pass shows. They live on the GPU only and are rebuilt
/// when the render size changes. A frame in flight keeps the textures it drew into, and their residency set,
/// alive itself, so a resize never frees them early.
struct SceneTargets {
    let width: Int
    let height: Int
    let index: any MTLTexture
    let object: any MTLTexture
    let depth: any MTLTexture
    /// The view under the 2D layer, warped if under water: what reaches the window.
    let screen: any MTLTexture
    /// A see-through 2D pixel over the screen: 0 for none, else 1 plus its palette index.
    let veil: any MTLTexture
    let residency: ResidencyGroup

    init(device: any MTLDevice, width: Int, height: Int) throws(MetalRendererError) {
        self.width = width
        self.height = height
        let readable: MTLTextureUsage = [.renderTarget, .shaderRead]
        index = try Self.texture(device, TargetFormat.index, width, height, usage: readable, label: "Scene indices")
        object = try Self.texture(device, TargetFormat.object, width, height, usage: .renderTarget, label: "Objects")
        depth = try Self.texture(device, TargetFormat.depth, width, height, usage: .renderTarget, label: "Depth")
        screen = try Self.texture(device, TargetFormat.index, width, height, usage: readable, label: "Screen")
        veil = try Self.texture(device, TargetFormat.veil, width, height, usage: readable, label: "Veil")
        residency = try ResidencyGroup(device: device, label: "Scene targets")
        residency.add([index, object, depth, screen, veil])
    }

    /// What a frame drawing into these targets keeps alive until it completes.
    var resources: [AnyObject] { [index, object, depth, screen, veil, residency] }

    func matches(width: Int, height: Int) -> Bool {
        self.width == width && self.height == height
    }

    /// The scene pass: indices cleared to the clear colour, no object, depth at the far plane.
    func scenePass(clearColor: UInt8) -> MTL4RenderPassDescriptor {
        let pass = MTL4RenderPassDescriptor()
        pass.colorAttachments[0].texture = index
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: Double(clearColor), green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[1].texture = object
        pass.colorAttachments[1].loadAction = .clear
        pass.colorAttachments[1].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[1].storeAction = .store
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .store
        return pass
    }

    /// The compose pass writes every pixel of the screen, so nothing is loaded.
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

    private static func texture(
        _ device: any MTLDevice, _ format: MTLPixelFormat, _ width: Int, _ height: Int, usage: MTLTextureUsage,
        label: String
    ) throws(MetalRendererError) -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: max(width, 1), height: max(height, 1), mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = usage
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw .unavailable("a \(width) by \(height) \(label.lowercased()) texture")
        }
        texture.label = label
        return texture
    }
}
