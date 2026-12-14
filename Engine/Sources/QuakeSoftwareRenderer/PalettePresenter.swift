// SPDX-License-Identifier: GPL-2.0-or-later
// Presentation replaces WinQuake's VID_Update and VID_SetPalette (vid_win.c): the indexed screen is expanded
// through the palette into a texture that shares memory with the CPU, then scaled into the window.
import Dispatch
import Foundation
import Metal
import QuakeAssets

/// Puts the software renderer's indexed screen on a Metal drawable.
///
/// Each frame, `upload` looks every index up in the palette and writes BGRA texels straight into a buffer
/// the GPU reads in place (unified memory, no copy). `encode` then draws that texture into the layout's
/// rectangle with nearest sampling, so every screen pixel stays a sharp block, into a Metal 4 command buffer.
/// The caller keeps `resources` alive and `residencySet` in use until that command buffer completes.
///
/// A presenter is made once for a Metal device. It owns the shared texel buffer, the texture over it
/// (``screenTexture``), the residency set that keeps them resident (``residencySet``), the render
/// pipeline and a one-texture argument table. It resizes the screen itself when ``upload(_:palette:)``
/// is given a framebuffer of another size.
///
/// ```swift
/// let presenter = try PalettePresenter(device: device)
/// presenter.upload(renderer.framebuffer, palette: palette)
/// presenter.encode(into: commandBuffer, target: drawable.texture, layout: layout)
/// ```
@MainActor
public final class PalettePresenter {
    /// The pixel format of the expanded screen and of the drawables this presenter writes to.
    public static let pixelFormat = MTLPixelFormat.bgra8Unorm

    /// The size of one expanded texel in bytes: blue, green, red and alpha.
    static let bytesPerTexel = 4

    /// The Metal device that owns every resource the presenter makes.
    public let device: any MTLDevice

    /// The render pipeline that draws the screen texture as one full-screen triangle.
    private let pipeline: any MTLRenderPipelineState

    /// The argument table that binds the screen texture to the fragment stage.
    private let arguments: any MTL4ArgumentTable

    /// The shared buffer the CPU writes expanded texels into and the GPU reads in place.
    private var texels: any MTLBuffer
    /// The screen as the GPU sees it: a view of `texels`, the size of the last framebuffer uploaded.
    public private(set) var screenTexture: any MTLTexture
    /// The residency set that keeps the screen resident.
    ///
    /// A new screen gets a new set, so a frame still drawing the old one keeps its own.
    public private(set) var residencySet: any MTLResidencySet

    /// How many texels each row of ``texels`` holds: the screen's width rounded up to the device's
    /// linear texture alignment.
    private var texelsPerRow: Int

    /// The palette as packed BGRA texels, rebuilt only when the palette changes.
    private var lookup = [UInt32](repeating: 0, count: Palette.colorCount)
    /// The palette ``lookup`` was built from, to detect a change.
    private var lookupPalette: [UInt8] = []

    /// Creates a presenter with a 320 by 200 screen, its pipeline and its argument table.
    ///
    /// - Parameter device: The Metal device to create resources on.
    /// - Throws: ``PresentationError/unavailable(_:)`` when the buffer, texture, residency set, argument
    ///   table or pipeline can't be created.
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

    /// Makes a shared buffer and a texture over it: the CPU writes, the GPU reads in place.
    ///
    /// Each row is padded to the device's linear texture alignment, so ``texelsPerRow`` can be larger
    /// than `width`.
    ///
    /// - Parameters:
    ///   - device: The Metal device to create the resources on.
    ///   - width: The screen's width in pixels.
    ///   - height: The screen's height in pixels.
    /// - Returns: The buffer, the texture over it, the number of texels in each buffer row, and a
    ///   committed residency set that holds the buffer.
    /// - Throws: ``PresentationError/unavailable(_:)`` when any of them can't be created.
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
    ///
    /// When the size changed, the buffer, texture and residency set are replaced, so read
    /// ``screenTexture``, ``residencySet`` and ``resources`` again afterwards. If the new screen can't be
    /// made, the old one is kept and the framebuffer is copied as far as it fits. The rows are expanded
    /// in bands that run at the same time, and the palette's lookup table is rebuilt only when `palette`
    /// differs from the last one.
    ///
    /// - Parameters:
    ///   - framebuffer: The screen's palette indices.
    ///   - palette: The palette as 768 bytes of red, green and blue, three for each of the 256 colours.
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
    ///
    /// The pass clears the whole target, draws one triangle with nearest sampling, and stores the
    /// result. Nothing is drawn when the command buffer can't make a render encoder.
    ///
    /// - Parameters:
    ///   - commandBuffer: The Metal 4 command buffer to record the pass into.
    ///   - target: The texture to draw on, usually a drawable's; its format must be ``pixelFormat``.
    ///   - layout: Where the screen lands in `target`; its `imageRect` is the viewport, in pixels.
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

    /// Rebuilds the lookup table, one opaque BGRA texel for each palette entry, as WinQuake's
    /// `VID_SetPalette` sets the video palette.
    ///
    /// - Parameter palette: The palette as 768 bytes of RGB. Entries past the end of the array stay as
    ///   they were.
    private func rebuildLookup(_ palette: [UInt8]) {
        lookupPalette = palette
        for index in 0..<Palette.colorCount where index * 3 + 2 < palette.count {
            let red = UInt32(palette[index * 3])
            let green = UInt32(palette[index * 3 + 1])
            let blue = UInt32(palette[index * 3 + 2])
            lookup[index] = blue | green << 8 | red << 16 | 0xFF00_0000
        }
    }

    /// Makes the render pipeline for the presentation shaders.
    ///
    /// The shaders are `Shaders/Presentation.metal`, which the build compiles into the module's default
    /// library.
    ///
    /// - Parameter device: The Metal device to compile for.
    /// - Returns: A pipeline that draws one triangle into a ``pixelFormat`` target.
    /// - Throws: ``PresentationError/unavailable(_:)`` when the compiler, library or pipeline fails.
    private static func makePipeline(device: any MTLDevice) throws(PresentationError) -> any MTLRenderPipelineState {
        do {
            let compiler = try device.makeCompiler(descriptor: MTL4CompilerDescriptor())
            let library = try device.makeDefaultLibrary(bundle: .module)
            let descriptor = MTL4RenderPipelineDescriptor()
            descriptor.vertexFunctionDescriptor = function("presentVertex", in: library)
            descriptor.fragmentFunctionDescriptor = function("presentFragment", in: library)
            descriptor.colorAttachments[0].pixelFormat = pixelFormat
            return try compiler.makeRenderPipelineState(descriptor: descriptor, compilerTaskOptions: nil)
        } catch {
            throw .unavailable("presentation pipeline: \(error)")
        }
    }

    /// Returns a descriptor for a named function in a shader library.
    ///
    /// - Parameters:
    ///   - name: The shader function's name.
    ///   - library: The library that holds it.
    /// - Returns: The function descriptor.
    private static func function(_ name: String, in library: any MTLLibrary) -> MTL4LibraryFunctionDescriptor {
        let descriptor = MTL4LibraryFunctionDescriptor()
        descriptor.name = name
        descriptor.library = library
        return descriptor
    }
}

/// Metal could not provide something the presenter needs.
///
/// ``PalettePresenter`` throws it from its initializer. It has one case, whose text names what failed,
/// so a caller can show it or fall back to another way of presenting.
///
/// ```swift
/// do {
///     presenter = try PalettePresenter(device: device)
/// } catch {
///     print(error)  // unavailable("presentation pipeline: …")
/// }
/// ```
public enum PresentationError: Error, Equatable {
    /// A Metal object couldn't be created.
    ///
    /// The associated value names the object, with the underlying error's text where there is one.
    case unavailable(String)
}

/// The buffers `upload` reads and writes, shared by its bands; each band writes only its own rows.
///
/// The pointers are only valid inside the `withUnsafeBufferPointer` closures that `upload` calls them
/// from, which is why the struct is `@unchecked Sendable`: bands run at the same time but never write the
/// same texel.
private struct PaletteBuffers: @unchecked Sendable {
    /// The framebuffer's palette indices.
    let pixels: UnsafeBufferPointer<UInt8>

    /// The palette as packed BGRA texels, 256 of them.
    let colors: UnsafeBufferPointer<UInt32>

    /// The shared texel buffer the screen texture is made over.
    let texels: UnsafeMutableBufferPointer<UInt32>
}
