// SPDX-License-Identifier: GPL-2.0-or-later
import Metal

/// The scene targets of the last frame, copied to the CPU: for tests, probes and tools.
public struct TargetSnapshot: Sendable {
    public let width: Int
    public let height: Int
    /// The 3D view's palette indices, before the 2D layer and the warp.
    public let indices: [UInt8]
    public let objects: [UInt32]
    /// Metal depth, 0 at the near plane and 1 at the far plane.
    public let depths: [Float]
    /// The finished screen of indices: the 2D layer over the (warped) view.
    public let screen: [UInt8]

    public func index(x: Int, y: Int) -> UInt8 { indices[y * width + x] }
    public func object(x: Int, y: Int) -> ObjectID { ObjectID(rawValue: objects[y * width + x]) }
    public func depth(x: Int, y: Int) -> Float { depths[y * width + x] }
}

extension MetalRenderer {
    /// Blocks until every frame committed so far has finished. Never called while drawing frames: only tools,
    /// tests and read-backs wait on the GPU.
    public func waitUntilIdle() {
        lastCommandBuffer?.waitUntilCompleted()
    }

    /// Copies the last frame's targets to the CPU, waiting for the copy to finish.
    public func readTargets() throws(MetalRendererError) -> TargetSnapshot {
        guard let targets else { throw .unavailable("a drawn frame to read") }
        let count = targets.width * targets.height
        let indexBuffer = try readBuffer(count, label: "Index read-back")
        let objectBuffer = try readBuffer(count * 4, label: "Object read-back")
        let depthBuffer = try readBuffer(count * 4, label: "Depth read-back")
        let screenBuffer = try readBuffer(count, label: "Screen read-back")
        guard let commandBuffer = queue.makeCommandBuffer(), let blit = commandBuffer.makeBlitCommandEncoder() else {
            throw .unavailable("a read-back command buffer")
        }
        commandBuffer.label = "Read-back"
        Self.copy(targets.index, bytesPerPixel: 1, to: indexBuffer, blit: blit)
        Self.copy(targets.object, bytesPerPixel: 4, to: objectBuffer, blit: blit)
        Self.copy(targets.depth, bytesPerPixel: 4, to: depthBuffer, blit: blit)
        Self.copy(targets.screen, bytesPerPixel: 1, to: screenBuffer, blit: blit)
        blit.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        if let error = commandBuffer.error { throw .commandFailed("\(error)") }
        return TargetSnapshot(
            width: targets.width, height: targets.height, indices: Self.values(indexBuffer, count: count),
            objects: Self.values(objectBuffer, count: count), depths: Self.values(depthBuffer, count: count),
            screen: Self.values(screenBuffer, count: count))
    }

    private func readBuffer(_ length: Int, label: String) throws(MetalRendererError) -> any MTLBuffer {
        guard let buffer = device.makeBuffer(length: max(length, 1), options: .storageModeShared) else {
            throw .unavailable("a \(length)-byte read-back buffer")
        }
        buffer.label = label
        return buffer
    }

    private static func copy(
        _ texture: any MTLTexture, bytesPerPixel: Int, to buffer: any MTLBuffer, blit: any MTLBlitCommandEncoder
    ) {
        blit.copy(
            from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1), to: buffer,
            destinationOffset: 0, destinationBytesPerRow: texture.width * bytesPerPixel,
            destinationBytesPerImage: texture.width * texture.height * bytesPerPixel)
    }

    private static func values<Value>(_ buffer: any MTLBuffer, count: Int) -> [Value] {
        let pointer = buffer.contents().bindMemory(to: Value.self, capacity: count)
        return Array(UnsafeBufferPointer(start: pointer, count: count))
    }
}

extension MetalRenderer {
    /// Runs the `layoutProbe` kernel and returns what the shader compiler says about every record in
    /// `ShaderLayout.records`: size, alignment, then each field's offset. Waits for the GPU.
    package func probeShaderLayouts() throws(MetalRendererError) -> [UInt32] {
        let count = ShaderLayout.records.reduce(0) { $0 + $1.valueCount }
        let buffer = try readBuffer(count * 4, label: "Layout probe")
        guard let commandBuffer = queue.makeCommandBuffer(), let encoder = commandBuffer.makeComputeCommandEncoder()
        else { throw .unavailable("a layout probe command buffer") }
        encoder.setComputePipelineState(pipelines.layoutProbe)
        encoder.setBuffer(buffer, offset: 0, index: 0)
        encoder.dispatchThreads(
            MTLSize(width: 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
        encoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        if let error = commandBuffer.error { throw .commandFailed("\(error)") }
        return Self.values(buffer, count: count)
    }
}
