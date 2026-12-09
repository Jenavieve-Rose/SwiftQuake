// SPDX-License-Identifier: GPL-2.0-or-later
import Metal

/// Metal could not provide something the renderer needs.
public enum MetalRendererError: Error, Equatable, CustomStringConvertible {
    /// The device, a queue, a buffer, a texture or a pipeline could not be made.
    case unavailable(String)
    /// The GPU reported an error running a command buffer.
    case commandFailed(String)

    public var description: String {
        switch self {
        case .unavailable(let what): "Metal could not provide \(what)"
        case .commandFailed(let reason): "the GPU failed a command buffer: \(reason)"
        }
    }
}

/// The pixel formats of the scene's targets. The scene is drawn in palette indices, as WinQuake draws it,
/// with the object that drew each pixel beside it.
enum TargetFormat {
    static let index = MTLPixelFormat.r8Uint
    static let veil = MTLPixelFormat.r16Uint
    static let object = MTLPixelFormat.r32Uint
    static let depth = MTLPixelFormat.depth32Float
    static let presentation = MTLPixelFormat.bgra8Unorm
}

/// Every pipeline and depth state the renderer draws with, compiled once per device.
struct RenderPipelines {
    let world: any MTLRenderPipelineState
    let model: any MTLRenderPipelineState
    let sprite: any MTLRenderPipelineState
    let particle: any MTLRenderPipelineState
    let calibration: any MTLRenderPipelineState
    let compose: any MTLRenderPipelineState
    let present: any MTLRenderPipelineState
    let layoutProbe: any MTLComputePipelineState
    /// Nearer wins and is written: the world, models and sprites.
    let depthLess: any MTLDepthStencilState
    /// Equal depth wins too: particles, which WinQuake draws over a surface at the same depth.
    let depthLessEqual: any MTLDepthStencilState

    init(device: any MTLDevice) throws(MetalRendererError) {
        let library: any MTLLibrary
        do {
            library = try device.makeLibrary(source: ShaderSource.library, options: nil)
        } catch {
            throw .unavailable("the shader library: \(error)")
        }
        world = try Self.scenePipeline(device, library, vertex: "worldVertex", fragment: "worldFragment")
        model = try Self.scenePipeline(device, library, vertex: "modelVertex", fragment: "modelFragment")
        sprite = try Self.scenePipeline(device, library, vertex: "spriteVertex", fragment: "spriteFragment")
        particle = try Self.scenePipeline(device, library, vertex: "particleVertex", fragment: "particleFragment")
        calibration = try Self.scenePipeline(
            device, library, vertex: "calibrationVertex", fragment: "calibrationFragment")
        compose = try Self.pipeline(device, library, vertex: "screenVertex", fragment: "composeFragment") {
            $0.colorAttachments[0].pixelFormat = TargetFormat.index
            $0.colorAttachments[1].pixelFormat = TargetFormat.veil
        }
        present = try Self.pipeline(device, library, vertex: "screenVertex", fragment: "presentFragment") {
            $0.colorAttachments[0].pixelFormat = TargetFormat.presentation
        }
        layoutProbe = try Self.computePipeline(device, library, function: "layoutProbe")
        depthLess = try Self.depthState(device, compare: .less)
        depthLessEqual = try Self.depthState(device, compare: .lessEqual)
    }

    // The scene's pipelines write a palette index and an object ID, depth tested.
    private static func scenePipeline(
        _ device: any MTLDevice, _ library: any MTLLibrary, vertex: String, fragment: String
    ) throws(MetalRendererError) -> any MTLRenderPipelineState {
        try pipeline(device, library, vertex: vertex, fragment: fragment) {
            $0.colorAttachments[0].pixelFormat = TargetFormat.index
            $0.colorAttachments[1].pixelFormat = TargetFormat.object
            $0.depthAttachmentPixelFormat = TargetFormat.depth
        }
    }

    private static func pipeline(
        _ device: any MTLDevice, _ library: any MTLLibrary, vertex: String, fragment: String,
        configure: (MTLRenderPipelineDescriptor) -> Void
    ) throws(MetalRendererError) -> any MTLRenderPipelineState {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = fragment
        descriptor.vertexFunction = library.makeFunction(name: vertex)
        descriptor.fragmentFunction = library.makeFunction(name: fragment)
        configure(descriptor)
        do {
            return try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            throw .unavailable("the \(fragment) pipeline: \(error)")
        }
    }

    private static func computePipeline(
        _ device: any MTLDevice, _ library: any MTLLibrary, function name: String
    ) throws(MetalRendererError) -> any MTLComputePipelineState {
        guard let function = library.makeFunction(name: name) else { throw .unavailable("the \(name) function") }
        do {
            return try device.makeComputePipelineState(function: function)
        } catch {
            throw .unavailable("the \(name) pipeline: \(error)")
        }
    }

    private static func depthState(_ device: any MTLDevice, compare: MTLCompareFunction) throws(MetalRendererError)
        -> any MTLDepthStencilState
    {
        let descriptor = MTLDepthStencilDescriptor()
        descriptor.depthCompareFunction = compare
        descriptor.isDepthWriteEnabled = true
        guard let state = device.makeDepthStencilState(descriptor: descriptor) else {
            throw .unavailable("a depth state")
        }
        return state
    }
}
