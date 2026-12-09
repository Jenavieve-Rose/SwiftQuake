// SPDX-License-Identifier: GPL-2.0-or-later
import Metal

/// The frames the CPU may build while the GPU still draws earlier ones, each with its own upload arena and
/// command allocator.
///
/// A slot is taken when a frame starts. Its commit is followed by a signal of the queue's progress event, and
/// the slot is free again once the GPU has signalled that value, so the CPU never waits on the GPU: when every
/// slot is still in flight the frame is skipped instead.
@MainActor
final class FrameSlots {
    /// Three frames: one on screen, one drawing, one being built.
    static let count = 3

    private let progress: any MTLSharedEvent
    /// The progress value each slot's last commit signals when the GPU finishes it.
    private var finishedAt = [UInt64](repeating: 0, count: count)
    /// Slots taken for a frame that is still being recorded.
    private var isRecording = [Bool](repeating: false, count: count)

    init(progress: any MTLSharedEvent) {
        self.progress = progress
    }

    /// Takes the first free slot, or nil when all are in flight.
    func acquire() -> Int? {
        let reached = progress.signaledValue
        guard let free = (0..<Self.count).first(where: { !isRecording[$0] && reached >= finishedAt[$0] }) else {
            return nil
        }
        isRecording[free] = true
        return free
    }

    /// The slot's frame was committed; it is free once the GPU signals `value`.
    func committed(_ slot: Int, finishingAt value: UInt64) {
        finishedAt[slot] = value
        isRecording[slot] = false
    }

    /// Gives back a slot whose frame was never committed.
    func abandon(_ slot: Int) {
        isRecording[slot] = false
    }

    /// How many slots are being recorded or are still on the GPU.
    var inFlightCount: Int {
        let reached = progress.signaledValue
        return (0..<Self.count).count { isRecording[$0] || reached < finishedAt[$0] }
    }
}

/// One frame's uploads: uniforms, face states, model vertices, particles and the 2D layer, packed into a
/// buffer the CPU writes and the GPU reads in place (unified memory, no copy).
///
/// Everything is appended before any of it is bound, so when the arena has to grow, the earlier offsets
/// still hold in the new buffer. The buffer is kept resident through the renderer's residency set.
final class UploadArena {
    /// Offsets are aligned for any record and for `setVertexBuffer` offsets on Apple GPUs.
    static let alignment = 256
    static let initialCapacity = 4 << 20

    private let device: any MTLDevice
    private let residency: ResidencyGroup
    private(set) var buffer: any MTLBuffer
    private(set) var usedBytes = 0

    init(device: any MTLDevice, residency: ResidencyGroup) throws(MetalRendererError) {
        self.device = device
        self.residency = residency
        guard let buffer = device.makeBuffer(length: Self.initialCapacity, options: .storageModeShared) else {
            throw .unavailable("an upload buffer")
        }
        buffer.label = "Frame uploads"
        self.buffer = buffer
        residency.add([buffer])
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
        // The old buffer belongs to this slot alone, whose previous frame has finished.
        residency.remove(buffer)
        residency.add([larger])
        buffer = larger
    }
}
