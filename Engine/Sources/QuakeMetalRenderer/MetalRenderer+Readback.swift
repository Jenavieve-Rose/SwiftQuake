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
        commands.waitUntilIdle()
    }

    /// Copies the last frame's targets to the CPU, waiting for the copy to finish.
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

    private func readBuffer(_ length: Int, label: String) throws(MetalRendererError) -> any MTLBuffer {
        guard let buffer = device.makeBuffer(length: max(length, 1), options: .storageModeShared) else {
            throw .unavailable("a \(length)-byte read-back buffer")
        }
        buffer.label = label
        return buffer
    }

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
        return Self.values(buffer, count: count)
    }
}
