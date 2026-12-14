// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Metal

/// An error that says Metal could not provide something the renderer needs.
///
/// Setup code throws it when a device, buffer, texture or pipeline can't be made; the renderer throws
/// ``commandFailed(_:)`` when the GPU reports an error running a command buffer.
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

/// The pixel formats of the scene's targets.
///
/// The scene is drawn in palette indices, as WinQuake draws it, with the object that drew each pixel beside
/// it. The palette is applied only when the finished frame is presented. ``SceneTargets`` makes textures
/// in these formats and ``RenderPipelines`` builds its pipelines for them.
enum TargetFormat {
    /// One palette index for each pixel, as WinQuake's 8-bit screen holds.
    static let index = MTLPixelFormat.r8Uint

    /// The 2D layer's see-through pixels: 0 for none, else 1 plus the palette index.
    static let veil = MTLPixelFormat.r16Uint

    /// The ID of the object that drew each pixel.
    static let object = MTLPixelFormat.r32Uint

    /// The scene's depth buffer.
    static let depth = MTLPixelFormat.depth32Float

    /// The format of the drawable a frame is shown in, with the palette already applied.
    static let presentation = MTLPixelFormat.bgra8Unorm
}

/// Every pipeline and depth state the renderer draws with, made once per device by the Metal 4 compiler.
///
/// The shaders are the `.metal` files in `Shaders`. The build compiles them into the module's default
/// library, so a mistake in one stops the build and nothing is compiled from source when the game starts.
///
/// The scene pipelines draw palette indices and object IDs. The compose and present pipelines turn the
/// finished scene into the screen the player sees. Nothing is built lazily, so the renderer never waits on
/// the compiler while drawing.
///
/// ```swift
/// let pipelines = try RenderPipelines(device: device)
/// encoder.setRenderPipelineState(pipelines.world)
/// encoder.setDepthStencilState(pipelines.depthLess)
/// ```
struct RenderPipelines {
    /// Draws brush-model faces: `worldVertex` and `worldFragment`.
    let world: any MTLRenderPipelineState

    /// Draws alias models: `modelVertex` and `modelFragment`.
    let model: any MTLRenderPipelineState

    /// Draws sprites: `spriteVertex` and `spriteFragment`.
    let sprite: any MTLRenderPipelineState

    /// Draws particles as screen squares: `particleVertex` and `particleFragment`.
    let particle: any MTLRenderPipelineState

    /// Draws the flat panels that tests use to check the targets: `calibrationVertex` and
    /// `calibrationFragment`.
    let calibration: any MTLRenderPipelineState

    /// Lays the 2D layer over the 3D view into the screen and veil textures: `composeFragment`.
    let compose: any MTLRenderPipelineState

    /// Shows the screen and veil textures in the drawable, through the palette: `presentFragment`.
    let present: any MTLRenderPipelineState

    /// The compose and present passes in one, for frames nobody reads back.
    let composePresent: any MTLRenderPipelineState

    /// Reports the size, alignment and field offsets of the shader records, for ``ShaderLayout``.
    let layoutProbe: any MTLComputePipelineState

    /// Nearer wins and is written: the world, models and sprites.
    let depthLess: any MTLDepthStencilState
    /// Equal depth wins too: particles, which WinQuake draws over a surface at the same depth.
    let depthLessEqual: any MTLDepthStencilState

    /// Creates every pipeline and depth state on `device`.
    ///
    /// - Parameter device: The device whose Metal 4 compiler builds the pipelines.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when the compiler or the module's default library
    ///   can't be made, a shader function is missing, or a pipeline or depth state fails to build.
    init(device: any MTLDevice) throws(MetalRendererError) {
        let compiler: any MTL4Compiler
        let library: any MTLLibrary
        do {
            compiler = try device.makeCompiler(descriptor: MTL4CompilerDescriptor())
            library = try device.makeDefaultLibrary(bundle: .module)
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

    /// Returns a depth state that compares with `compare` and writes depth.
    ///
    /// - Parameters:
    ///   - device: The device that makes the state.
    ///   - compare: The test a fragment's depth must pass against the stored depth.
    /// - Returns: The depth-stencil state.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when the device can't make the state.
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

/// A helper that builds pipelines from one library with the Metal 4 compiler.
///
/// Depth formats are not part of a Metal 4 pipeline: they come from the render pass. ``RenderPipelines``
/// makes one builder and calls it for each pipeline.
private struct PipelineBuilder {
    /// The compiler that builds every pipeline.
    let compiler: any MTL4Compiler

    /// The library that holds the shader functions, looked up by name.
    let library: any MTLLibrary

    /// Builds a scene pipeline, which writes a palette index and an object ID.
    ///
    /// The render pass adds the depth buffer.
    ///
    /// - Parameters:
    ///   - vertex: The name of the vertex function in ``library``.
    ///   - fragment: The name of the fragment function in ``library``.
    /// - Returns: The pipeline state, with the formats of ``TargetFormat/index`` and
    ///   ``TargetFormat/object`` on its two colour attachments.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when the pipeline fails to build.
    func scene(vertex: String, fragment: String) throws(MetalRendererError) -> any MTLRenderPipelineState {
        try render(vertex: vertex, fragment: fragment) {
            $0.colorAttachments[0].pixelFormat = TargetFormat.index
            $0.colorAttachments[1].pixelFormat = TargetFormat.object
        }
    }

    /// Builds a render pipeline from two functions of the library.
    ///
    /// - Parameters:
    ///   - vertex: The name of the vertex function in ``library``.
    ///   - fragment: The name of the fragment function; the pipeline is labelled with it.
    ///   - configure: Called once, before compiling, with the descriptor; sets the colour attachment formats.
    /// - Returns: The pipeline state.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when the pipeline fails to build.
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

    /// Builds a compute pipeline from one function of the library.
    ///
    /// - Parameter name: The name of the kernel in ``library``; the pipeline is labelled with it.
    /// - Returns: The pipeline state.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when the pipeline fails to build.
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

    /// Returns a descriptor that names a function of ``library``.
    ///
    /// - Parameter name: The function's name in the library.
    /// - Returns: The function descriptor.
    private func function(_ name: String) -> MTL4LibraryFunctionDescriptor {
        let descriptor = MTL4LibraryFunctionDescriptor()
        descriptor.name = name
        descriptor.library = library
        return descriptor
    }
}
