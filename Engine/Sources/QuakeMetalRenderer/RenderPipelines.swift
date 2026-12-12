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

/// Every pipeline and depth state the renderer draws with, compiled once per device by the Metal 4 compiler.
struct RenderPipelines {
    let world: any MTLRenderPipelineState
    let model: any MTLRenderPipelineState
    let sprite: any MTLRenderPipelineState
    let particle: any MTLRenderPipelineState
    let calibration: any MTLRenderPipelineState
    let compose: any MTLRenderPipelineState
    let present: any MTLRenderPipelineState
    /// The compose and present passes in one, for frames nobody reads back.
    let composePresent: any MTLRenderPipelineState
    let layoutProbe: any MTLComputePipelineState
    /// Nearer wins and is written: the world, models and sprites.
    let depthLess: any MTLDepthStencilState
    /// Equal depth wins too: particles, which WinQuake draws over a surface at the same depth.
    let depthLessEqual: any MTLDepthStencilState

    init(device: any MTLDevice) throws(MetalRendererError) {
        let compiler: any MTL4Compiler
        let library: any MTLLibrary
        do {
            compiler = try device.makeCompiler(descriptor: MTL4CompilerDescriptor())
            let source = MTL4LibraryDescriptor()
            source.source = ShaderSource.library
            source.name = "SwiftQuake"
            library = try compiler.makeLibrary(descriptor: source)
        } catch {
            throw .unavailable("the shader library: \(error)")
        }
        let build = PipelineBuilder(compiler: compiler, library: library)
        world = try build.scene(vertex: "worldVertex", fragment: "worldFragment")
        model = try build.scene(vertex: "modelVertex", fragment: "modelFragment")
        sprite = try build.scene(vertex: "spriteVertex", fragment: "spriteFragment")
        particle = try build.scene(vertex: "particleVertex", fragment: "particleFragment")
        calibration = try build.scene(vertex: "calibrationVertex", fragment: "calibrationFragment")
        compose = try build.render(vertex: "screenVertex", fragment: "composeFragment") {
            $0.colorAttachments[0].pixelFormat = TargetFormat.index
            $0.colorAttachments[1].pixelFormat = TargetFormat.veil
        }
        present = try build.render(vertex: "screenVertex", fragment: "presentFragment") {
            $0.colorAttachments[0].pixelFormat = TargetFormat.presentation
        }
        composePresent = try build.render(vertex: "screenVertex", fragment: "composePresentFragment") {
            $0.colorAttachments[0].pixelFormat = TargetFormat.presentation
        }
        layoutProbe = try build.compute(function: "layoutProbe")
        depthLess = try Self.depthState(device, compare: .less)
        depthLessEqual = try Self.depthState(device, compare: .lessEqual)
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

/// Builds pipelines from one library with the Metal 4 compiler. Depth formats are not part of a Metal 4
/// pipeline: they come from the render pass.
private struct PipelineBuilder {
    let compiler: any MTL4Compiler
    let library: any MTLLibrary

    // The scene's pipelines write a palette index and an object ID; the pass adds the depth buffer.
    func scene(vertex: String, fragment: String) throws(MetalRendererError) -> any MTLRenderPipelineState {
        try render(vertex: vertex, fragment: fragment) {
            $0.colorAttachments[0].pixelFormat = TargetFormat.index
            $0.colorAttachments[1].pixelFormat = TargetFormat.object
        }
    }

    func render(vertex: String, fragment: String, configure: (MTL4RenderPipelineDescriptor) -> Void)
        throws(MetalRendererError) -> any MTLRenderPipelineState
    {
        let descriptor = MTL4RenderPipelineDescriptor()
        descriptor.label = fragment
        descriptor.vertexFunctionDescriptor = function(vertex)
        descriptor.fragmentFunctionDescriptor = function(fragment)
        configure(descriptor)
        do {
            return try compiler.makeRenderPipelineState(descriptor: descriptor, compilerTaskOptions: nil)
        } catch {
            throw .unavailable("the \(fragment) pipeline: \(error)")
        }
    }

    func compute(function name: String) throws(MetalRendererError) -> any MTLComputePipelineState {
        let descriptor = MTL4ComputePipelineDescriptor()
        descriptor.label = name
        descriptor.computeFunctionDescriptor = function(name)
        do {
            return try compiler.makeComputePipelineState(descriptor: descriptor, compilerTaskOptions: nil)
        } catch {
            throw .unavailable("the \(name) pipeline: \(error)")
        }
    }

    private func function(_ name: String) -> MTL4LibraryFunctionDescriptor {
        let descriptor = MTL4LibraryFunctionDescriptor()
        descriptor.name = name
        descriptor.library = library
        return descriptor
    }
}
