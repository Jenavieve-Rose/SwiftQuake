// SPDX-License-Identifier: GPL-2.0-or-later
import Metal

/// The scene targets of the last frame, copied to the CPU: for tests, probes and tools.
///
/// ``MetalRenderer/readTargets()`` makes a snapshot; nothing else does. The arrays are the render targets'
/// own size (``width`` by ``height``), which depends on ``MetalRenderer/resolution``, not on the window.
/// Each holds one value for each pixel in row order, the top row first, so pixel `(x, y)` is at
/// `y * width + x`. ``index(x:y:)``, ``object(x:y:)`` and ``depth(x:y:)`` do that arithmetic.
///
/// ```swift
/// renderer.keepsTargets = true
/// try renderer.render(frame, to: target)
/// let snapshot = try renderer.readTargets()
/// let palette = snapshot.index(x: 160, y: 100)
/// let covered = snapshot.object(x: 160, y: 100).kind
/// ```
public struct TargetSnapshot: Sendable {
    /// The width of every array, in render pixels.
    public let width: Int

    /// The height of every array, in render pixels.
    public let height: Int

    /// The 3D view's palette indices, before the 2D layer and the warp.
    public let indices: [UInt8]

    /// What drew each pixel, as the raw value of an ``ObjectID``.
    public let objects: [UInt32]

    /// Metal depth, 0 at the near plane and 1 at the far plane.
    public let depths: [Float]
    /// The finished screen of indices: the 2D layer over the (warped) view.
    public let screen: [UInt8]

    /// Returns the palette index of the 3D view at a pixel.
    ///
    /// - Parameters:
    ///   - x: The column, from 0 at the left to `width - 1`.
    ///   - y: The row, from 0 at the top to `height - 1`.
    /// - Returns: The element of ``indices`` for that pixel.
    public func index(x: Int, y: Int) -> UInt8 { indices[y * width + x] }

    /// Returns what drew a pixel of the 3D view.
    ///
    /// - Parameters:
    ///   - x: The column, from 0 at the left to `width - 1`.
    ///   - y: The row, from 0 at the top to `height - 1`.
    /// - Returns: The element of ``objects`` for that pixel, as an ``ObjectID``.
    public func object(x: Int, y: Int) -> ObjectID { ObjectID(rawValue: objects[y * width + x]) }

    /// Returns the Metal depth of the 3D view at a pixel.
    ///
    /// - Parameters:
    ///   - x: The column, from 0 at the left to `width - 1`.
    ///   - y: The row, from 0 at the top to `height - 1`.
    /// - Returns: The element of ``depths`` for that pixel, 0 at the near plane and 1 at the far plane.
    public func depth(x: Int, y: Int) -> Float { depths[y * width + x] }
}

extension MetalRenderer {
    /// Blocks until every frame committed so far has finished.
    ///
    /// Never called while drawing frames: only tools, tests and read-backs wait on the GPU.
    public func waitUntilIdle() {
        commands.waitUntilIdle()
    }

    /// Copies the last frame's targets to the CPU, waiting for the copy to finish.
    ///
    /// ``keepsTargets`` must have been on when the frame was drawn, and the frame must have been rendered
    /// at least once since. The call blocks until the GPU has finished the frame and the copy, so it is for
    /// tests and tools, never for the frame loop.
    ///
    /// ```swift
    /// renderer.keepsTargets = true
    /// try renderer.render(frame, to: target)
    /// let snapshot = try renderer.readTargets()
    /// ```
    ///
    /// - Returns: The index, object, depth and screen targets, one value for each render pixel.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when no frame was kept or a buffer or encoder can't be
    ///   made, and ``MetalRendererError/commandFailed(_:)`` when the GPU reports an error.
    public func readTargets() throws(MetalRendererError) -> TargetSnapshot {
        guard let targets, let screen = targets.screen else {
            throw .unavailable("a drawn frame to read (keepsTargets is off)")
        }
        let count = targets.width * targets.height
        let indexBuffer = try readBuffer(count, label: "Index read-back")
        let objectBuffer = try readBuffer(count * 4, label: "Object read-back")
        let depthBuffer = try readBuffer(count * 4, label: "Depth read-back")
        let screenBuffer = try readBuffer(count, label: "Screen read-back")
        let buffers = try ResidencyGroup(device: device, label: "Read-back")
        buffers.add([indexBuffer, objectBuffer, depthBuffer, screenBuffer])
        try commands.runAndWait(label: "Read-back", residency: [buffers.prepared, targets.residency.prepared]) {
            commandBuffer throws(MetalRendererError) in
            // Metal 4 copies are compute work; they wait for the frame's render passes to finish writing.
            guard let copier = commandBuffer.makeComputeCommandEncoder() else {
                throw .unavailable("a read-back encoder")
            }
            copier.barrier(afterQueueStages: .fragment, beforeStages: .blit, visibilityOptions: .device)
            Self.copy(targets.index, bytesPerPixel: 1, to: indexBuffer, copier: copier)
            Self.copy(targets.object, bytesPerPixel: 4, to: objectBuffer, copier: copier)
            Self.copy(targets.depth, bytesPerPixel: 4, to: depthBuffer, copier: copier)
            Self.copy(screen, bytesPerPixel: 1, to: screenBuffer, copier: copier)
            copier.endEncoding()
        }
        return TargetSnapshot(
            width: targets.width, height: targets.height, indices: Self.values(indexBuffer, count: count),
            objects: Self.values(objectBuffer, count: count), depths: Self.values(depthBuffer, count: count),
            screen: Self.values(screenBuffer, count: count))
    }

    /// Returns a new shared buffer for the GPU to write and the CPU to read.
    ///
    /// - Parameters:
    ///   - length: The size in bytes; a length below 1 makes a 1-byte buffer.
    ///   - label: The name the buffer shows in a GPU capture.
    /// - Returns: The buffer.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when the device can't make it.
    private func readBuffer(_ length: Int, label: String) throws(MetalRendererError) -> any MTLBuffer {
        guard let buffer = device.makeBuffer(length: max(length, 1), options: .storageModeShared) else {
            throw .unavailable("a \(length)-byte read-back buffer")
        }
        buffer.label = label
        return buffer
    }

    /// Encodes a copy of a whole texture into a buffer, tightly packed, one row after another.
    ///
    /// - Parameters:
    ///   - texture: The texture to copy, level 0 of slice 0.
    ///   - bytesPerPixel: The size of one pixel in bytes.
    ///   - buffer: The buffer to copy into, at least `texture.width * texture.height * bytesPerPixel` long.
    ///   - copier: The encoder to add the copy to.
    private static func copy(
        _ texture: any MTLTexture, bytesPerPixel: Int, to buffer: any MTLBuffer,
        copier: any MTL4ComputeCommandEncoder
    ) {
        copier.copy(
            sourceTexture: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1), destinationBuffer: buffer,
            destinationOffset: 0, destinationBytesPerRow: texture.width * bytesPerPixel,
            destinationBytesPerImage: texture.width * texture.height * bytesPerPixel)
    }

    /// Returns the first `count` values of type `Value` that a buffer holds.
    ///
    /// - Parameters:
    ///   - buffer: A shared buffer that the GPU has finished writing.
    ///   - count: How many values to read; the buffer must hold at least that many.
    /// - Returns: A copy of the values.
    private static func values<Value>(_ buffer: any MTLBuffer, count: Int) -> [Value] {
        let pointer = buffer.contents().bindMemory(to: Value.self, capacity: count)
        return Array(UnsafeBufferPointer(start: pointer, count: count))
    }
}

extension MetalRenderer {
    /// Runs the `layoutProbe` kernel and returns what the shader compiler says about every record it lists:
    /// size, alignment, then each field's offset.
    ///
    /// Waits for the GPU.
    ///
    /// The kernel lists its records by hand (`Shaders/LayoutProbe.metal`), so it can fall out of step with
    /// ``ShaderLayout/records``. The result has as many numbers as the kernel reports, up to one more than
    /// Swift expects: a count that differs from Swift's means the two lists differ.
    ///
    /// ```swift
    /// let probed = try renderer.probeShaderLayouts()
    /// var next = 0
    /// for record in ShaderLayout.records {
    ///     let values = probed[next..<(next + record.valueCount)].map(Int.init)
    ///     next += record.valueCount
    /// }
    /// ```
    ///
    /// - Returns: For each record in the kernel's order: its size, its alignment, then the offset of each
    ///   field, all in bytes.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when a buffer, argument table or encoder can't be
    ///   made, and ``MetalRendererError/commandFailed(_:)`` when the GPU reports an error.
    package func probeShaderLayouts() throws(MetalRendererError) -> [UInt32] {
        // One slot for the count, then one more number than Swift expects, so a longer report shows.
        let capacity = ShaderLayout.records.reduce(0) { $0 + $1.valueCount } + 1
        let buffer = try readBuffer((capacity + 1) * 4, label: "Layout probe")
        buffer.contents().storeBytes(of: UInt32(capacity), as: UInt32.self)
        let arguments = try device.makeArgumentTable(buffers: 1, textures: 0, label: "Layout probe")
        arguments.bind(buffer, at: 0)
        let resident = try ResidencyGroup(device: device, label: "Layout probe")
        resident.add([buffer])
        try commands.runAndWait(label: "Layout probe", residency: [resident.prepared]) {
            commandBuffer throws(MetalRendererError) in
            guard let encoder = commandBuffer.makeComputeCommandEncoder() else {
                throw .unavailable("a layout probe encoder")
            }
            encoder.setComputePipelineState(pipelines.layoutProbe)
            encoder.setArgumentTable(arguments)
            encoder.dispatchThreads(
                threadsPerGrid: MTLSize(width: 1, height: 1, depth: 1),
                threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
            encoder.endEncoding()
        }
        let report: [UInt32] = Self.values(buffer, count: capacity + 1)
        return Array(report[1...min(Int(report[0]), capacity)])
    }
}
