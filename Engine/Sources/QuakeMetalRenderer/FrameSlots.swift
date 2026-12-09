// SPDX-License-Identifier: GPL-2.0-or-later
import Metal
import Synchronization

/// The frames the CPU may build while the GPU still draws earlier ones, each with its own upload arena.
///
/// A slot is taken when a frame starts and handed back by its command buffer's completion handler, so the
/// CPU never waits on the GPU: when every slot is still in flight the frame is skipped instead.
final class FrameSlots: Sendable {
    /// Three frames: one on screen, one drawing, one being built.
    static let count = 3

    private let busy = Mutex([Bool](repeating: false, count: count))

    /// Takes the first free slot, or nil when all are in flight.
    func acquire() -> Int? {
        busy.withLock { slots in
            guard let free = slots.firstIndex(of: false) else { return nil }
            slots[free] = true
            return free
        }
    }

    /// Called from a command buffer's completion handler, on any thread.
    func release(_ slot: Int) {
        busy.withLock { $0[slot] = false }
    }

    /// How many slots the GPU still holds.
    var inFlightCount: Int {
        busy.withLock { $0.count(where: { $0 }) }
    }
}

/// One frame's uploads: uniforms, face states, model vertices, particles and the 2D layer, packed into a
/// buffer the CPU writes and the GPU reads in place (unified memory, no copy).
///
/// Everything is appended before any of it is bound, so when the arena has to grow, the earlier offsets
/// still hold in the new buffer.
final class UploadArena {
    /// Offsets are aligned for any record and for `setVertexBuffer` offsets on Apple GPUs.
    static let alignment = 256
    static let initialCapacity = 4 << 20

    private let device: any MTLDevice
    private(set) var buffer: any MTLBuffer
    private(set) var usedBytes = 0

    init(device: any MTLDevice) throws(MetalRendererError) {
        self.device = device
        guard let buffer = device.makeBuffer(length: Self.initialCapacity, options: .storageModeShared) else {
            throw .unavailable("an upload buffer")
        }
        buffer.label = "Frame uploads"
        self.buffer = buffer
    }

    /// Starts a new frame. Only call once the GPU has finished the slot's previous frame.
    func reset() {
        usedBytes = 0
    }

    /// Copies `values` into the arena and returns their byte offset.
    func append<Record>(_ values: [Record]) throws(MetalRendererError) -> Int {
        let length = values.count * MemoryLayout<Record>.stride
        let offset = try reserve(max(length, 1))
        values.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            buffer.contents().advanced(by: offset).copyMemory(from: base, byteCount: length)
        }
        return offset
    }

    /// Copies one record into the arena and returns its byte offset.
    func append<Record>(_ value: Record) throws(MetalRendererError) -> Int {
        try append([value])
    }

    private func reserve(_ length: Int) throws(MetalRendererError) -> Int {
        let offset = (usedBytes + Self.alignment - 1) / Self.alignment * Self.alignment
        if offset + length > buffer.length { try grow(toFit: offset + length) }
        usedBytes = offset + length
        return offset
    }

    private func grow(toFit length: Int) throws(MetalRendererError) {
        var capacity = buffer.length
        while capacity < length { capacity *= 2 }
        guard let larger = device.makeBuffer(length: capacity, options: .storageModeShared) else {
            throw .unavailable("an upload buffer of \(capacity) bytes")
        }
        larger.label = buffer.label
        larger.contents().copyMemory(from: buffer.contents(), byteCount: usedBytes)
        buffer = larger
    }
}
