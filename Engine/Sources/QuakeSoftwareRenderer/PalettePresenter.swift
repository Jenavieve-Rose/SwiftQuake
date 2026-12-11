// SPDX-License-Identifier: GPL-2.0-or-later
// Presentation replaces WinQuake's VID_Update and VID_SetPalette (vid_win.c): the indexed screen is expanded
// through the palette into a texture that shares memory with the CPU, then scaled into the window.
import Dispatch
import Metal
import QuakeAssets

/// Puts the software renderer's indexed screen on a Metal drawable.
///
/// Each frame, `upload` looks every index up in the palette and writes BGRA texels straight into a buffer
/// the GPU reads in place (unified memory, no copy). `encode` then draws that texture into the layout's
/// rectangle with nearest sampling, so every screen pixel stays a sharp block, into a Metal 4 command buffer.
/// The caller keeps `resources` alive and `residencySet` in use until that command buffer completes.
@MainActor
public final class PalettePresenter {
    /// The pixel format of the expanded screen and of the drawables this presenter writes to.
    public static let pixelFormat = MTLPixelFormat.bgra8Unorm
    static let bytesPerTexel = 4

    public let device: any MTLDevice
    private let pipeline: any MTLRenderPipelineState
    private let arguments: any MTL4ArgumentTable
    private var texels: any MTLBuffer
    /// The screen as the GPU sees it: a view of `texels`, the size of the last framebuffer uploaded.
    public private(set) var screenTexture: any MTLTexture
    /// Keeps the screen resident. A new screen gets a new set, so a frame still drawing the old one keeps its own.
    public private(set) var residencySet: any MTLResidencySet
    private var texelsPerRow: Int
    /// The palette as packed BGRA texels, rebuilt only when the palette changes.
    private var lookup = [UInt32](repeating: 0, count: Palette.colorCount)
    private var lookupPalette: [UInt8] = []

    public init(device: any MTLDevice) throws(PresentationError) {
        self.device = device
        (texels, screenTexture, texelsPerRow, residencySet) = try Self.makeScreen(
            device: device, width: ViewProjection.screenWidth, height: ViewProjection.screenHeight)
        pipeline = try Self.makePipeline(device: device)
        let table = MTL4ArgumentTableDescriptor()
        table.maxTextureBindCount = 1
        table.label = "Software screen"
        do {
            arguments = try device.makeArgumentTable(descriptor: table)
        } catch {
            throw .unavailable("argument table: \(error)")
        }
    }

    /// What a frame drawing the screen must keep alive until it completes.
    public var resources: [AnyObject] { [texels, screenTexture, residencySet] }

    // A shared buffer and a texture over it: the CPU writes, the GPU reads in place.
    private static func makeScreen(device: any MTLDevice, width: Int, height: Int) throws(PresentationError) -> (
        any MTLBuffer, any MTLTexture, Int, any MTLResidencySet
    ) {
        let alignment = device.minimumLinearTextureAlignment(for: Self.pixelFormat)
        let rowBytes = (width * Self.bytesPerTexel + alignment - 1) / alignment * alignment
        guard let buffer = device.makeBuffer(length: rowBytes * height, options: .storageModeShared) else {
            throw .unavailable("screen buffer")
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = .shaderRead
        guard let texture = buffer.makeTexture(descriptor: descriptor, offset: 0, bytesPerRow: rowBytes) else {
            throw .unavailable("screen texture")
        }
        let residency: any MTLResidencySet
        do {
            residency = try device.makeResidencySet(descriptor: MTLResidencySetDescriptor())
        } catch {
            throw .unavailable("screen residency set: \(error)")
        }
        residency.addAllocation(buffer)
        residency.commit()
        return (buffer, texture, rowBytes / Self.bytesPerTexel, residency)
    }

    /// Expands `framebuffer` through `palette` (768 bytes of RGB) into the screen texture, resizing the
    /// texture first when the video mode changed.
    public func upload(_ framebuffer: IndexedFramebuffer, palette: [UInt8]) {
        if framebuffer.width != screenTexture.width || framebuffer.height != screenTexture.height,
            let screen = try? Self.makeScreen(device: device, width: framebuffer.width, height: framebuffer.height)
        {
            (texels, screenTexture, texelsPerRow, residencySet) = screen
        }
        if palette != lookupPalette { rebuildLookup(palette) }
        let height = screenTexture.height
        let count = texelsPerRow * height
        let destination = UnsafeMutableBufferPointer(
            start: texels.contents().bindMemory(to: UInt32.self, capacity: count), count: count)
        let width = min(framebuffer.width, screenTexture.width)
        let rows = min(framebuffer.height, height, framebuffer.pixels.count / max(framebuffer.width, 1))
        guard lookup.count == Palette.colorCount else { return }
        // Read through buffer pointers: the rows above fit both buffers, and a byte indexes all 256 colours.
        // Bands of rows run on the performance cores at once, as the 3D view's do (ScreenBand.swift); each
        // writes only its own rows of the texture.
        framebuffer.pixels.withUnsafeBufferPointer { pixels in
            lookup.withUnsafeBufferPointer { colors in
                let buffers = PaletteBuffers(pixels: pixels, colors: colors, texels: destination)
                let sourceWidth = framebuffer.width
                let texelsPerRow = texelsPerRow
                let bands = IndexedFramebuffer.bands(for: 0..<rows)
                DispatchQueue.concurrentPerform(iterations: bands.count) { index in
                    for row in Int(bands[index].lowerBound)..<Int(bands[index].upperBound) {
                        let source = row * sourceWidth
                        let target = row * texelsPerRow
                        for column in 0..<width {
                            buffers.texels[target + column] = buffers.colors[Int(buffers.pixels[source + column])]
                        }
                    }
                }
            }
        }
    }

    /// Clears `target` to black and draws the screen texture into the layout's rectangle.
    public func encode(
        into commandBuffer: any MTL4CommandBuffer, target: any MTLTexture, layout: PresentationLayout
    ) {
        let pass = MTL4RenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        let rect = layout.imageRect
        encoder.setViewport(
            MTLViewport(
                originX: Double(rect.x), originY: Double(rect.y), width: Double(rect.width),
                height: Double(rect.height), znear: 0, zfar: 1))
        encoder.setRenderPipelineState(pipeline)
        encoder.setArgumentTable(arguments, stages: .fragment)
        arguments.setTexture(screenTexture.gpuResourceID, index: 0)
        encoder.drawPrimitives(primitiveType: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    // VID_SetPalette: one opaque BGRA texel per palette entry.
    private func rebuildLookup(_ palette: [UInt8]) {
        lookupPalette = palette
        for index in 0..<Palette.colorCount where index * 3 + 2 < palette.count {
            let red = UInt32(palette[index * 3])
            let green = UInt32(palette[index * 3 + 1])
            let blue = UInt32(palette[index * 3 + 2])
            lookup[index] = blue | green << 8 | red << 16 | 0xFF00_0000
        }
    }

    private static func makePipeline(device: any MTLDevice) throws(PresentationError) -> any MTLRenderPipelineState {
        do {
            let compiler = try device.makeCompiler(descriptor: MTL4CompilerDescriptor())
            let source = MTL4LibraryDescriptor()
            source.source = shaderSource
            source.name = "Software presentation"
            let library = try compiler.makeLibrary(descriptor: source)
            let descriptor = MTL4RenderPipelineDescriptor()
            descriptor.vertexFunctionDescriptor = function("presentVertex", in: library)
            descriptor.fragmentFunctionDescriptor = function("presentFragment", in: library)
            descriptor.colorAttachments[0].pixelFormat = pixelFormat
            return try compiler.makeRenderPipelineState(descriptor: descriptor, compilerTaskOptions: nil)
        } catch {
            throw .unavailable("presentation pipeline: \(error)")
        }
    }

    private static func function(_ name: String, in library: any MTLLibrary) -> MTL4LibraryFunctionDescriptor {
        let descriptor = MTL4LibraryFunctionDescriptor()
        descriptor.name = name
        descriptor.library = library
        return descriptor
    }

    /// One triangle that covers the viewport; texture coordinates run 0 to 1 across it.
    private static let shaderSource = """
        #include <metal_stdlib>
        using namespace metal;

        struct Corner {
            float4 position [[position]];
            float2 coordinate;
        };

        vertex Corner presentVertex(uint vertexID [[vertex_id]]) {
            float2 coordinate = float2((vertexID << 1) & 2, vertexID & 2);
            Corner corner;
            corner.position = float4(coordinate * float2(2, -2) + float2(-1, 1), 0, 1);
            corner.coordinate = coordinate;
            return corner;
        }

        fragment float4 presentFragment(Corner corner [[stage_in]], texture2d<float> screen [[texture(0)]]) {
            constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
            return screen.sample(nearest, corner.coordinate);
        }
        """
}

/// Metal could not provide something the presenter needs.
public enum PresentationError: Error, Equatable {
    case unavailable(String)
}

/// The buffers `upload` reads and writes, shared by its bands; each band writes only its own rows.
private struct PaletteBuffers: @unchecked Sendable {
    let pixels: UnsafeBufferPointer<UInt8>
    let colors: UnsafeBufferPointer<UInt32>
    let texels: UnsafeMutableBufferPointer<UInt32>
}
