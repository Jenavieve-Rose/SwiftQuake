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

    /// The event the queue signals as the GPU finishes each frame.
    private let progress: any MTLSharedEvent

    /// The progress value each slot's last commit signals when the GPU finishes it.
    private var finishedAt = [UInt64](repeating: 0, count: count)
    /// Slots taken for a frame that is still being recorded.
    private var isRecording = [Bool](repeating: false, count: count)

    /// Creates a set of slots that are all free.
    ///
    /// - Parameter progress: The event whose signalled value says how far the GPU has got.
    init(progress: any MTLSharedEvent) {
        self.progress = progress
    }

    /// Takes the first free slot, or nil when all are in flight.
    ///
    /// ```swift
    /// guard let slot = slots.acquire() else { return nil }
    /// ```
    ///
    /// - Returns: The slot's number, from 0 up to ``count``, or `nil` when every slot is being recorded or
    ///   is still on the GPU.
    func acquire() -> Int? {
        let reached = progress.signaledValue
        guard let free = (0..<Self.count).first(where: { !isRecording[$0] && reached >= finishedAt[$0] }) else {
            return nil
        }
        isRecording[free] = true
        return free
    }

    /// Records that a slot's frame was committed; the slot is free once the GPU signals `value`.
    ///
    /// - Parameters:
    ///   - slot: The slot that ``acquire()`` returned.
    ///   - value: The progress value the commit's command buffer signals when the GPU finishes.
    func committed(_ slot: Int, finishingAt value: UInt64) {
        finishedAt[slot] = value
        isRecording[slot] = false
    }

    /// Gives back a slot whose frame was never committed.
    ///
    /// - Parameter slot: The slot that ``acquire()`` returned.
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
/// ``FrameSlots/count`` arenas are made when the renderer starts, one for each slot. A frame calls
/// ``reset()``, then `append` for each record it needs, and binds ``buffer`` at the returned
/// offsets.
///
/// Everything is appended before any of it is bound, so when the arena has to grow, the earlier offsets
/// still hold in the new buffer. The buffer is kept resident through the renderer's residency set.
///
/// ```swift
/// arena.reset()
/// let sceneOffset = try arena.append(scene)
/// let styleOffset = try arena.append(styles)
/// ```
final class UploadArena {
    /// The alignment of every offset, in bytes.
    ///
    /// Offsets are aligned for any record and for `setVertexBuffer` offsets on Apple GPUs.
    static let alignment = 256

    /// The size of a new arena's buffer, in bytes: 4 MiB.
    static let initialCapacity = 4 << 20

    /// The device that makes the buffer, and a larger one when the buffer fills.
    private let device: any MTLDevice

    /// The residency set the current buffer is a member of.
    private let residency: ResidencyGroup

    /// The shared buffer the CPU writes and the GPU reads.
    ///
    /// The buffer is replaced by a larger one when the arena grows, so don't keep it across appends.
    private(set) var buffer: any MTLBuffer

    /// The bytes used so far in the frame, counting the padding that aligns each offset.
    private(set) var usedBytes = 0

    /// Creates an arena with a buffer of ``initialCapacity`` bytes and makes it resident.
    ///
    /// - Parameters:
    ///   - device: The device that makes the buffer.
    ///   - residency: The residency set to add the buffer to.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when the device can't make the buffer.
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

    /// Starts a new frame by treating the whole buffer as free.
    ///
    /// - Precondition: The GPU has finished the slot's previous frame.
    func reset() {
        usedBytes = 0
    }

    /// Copies `values` into the arena and returns their byte offset.
    ///
    /// The values are laid out at the record's stride, one after another, starting at an offset that is a
    /// multiple of ``alignment``. An empty array still takes one byte, so its offset is distinct.
    ///
    /// ```swift
    /// let offset = try arena.append(indices)
    /// ```
    ///
    /// - Parameter values: The records to copy.
    /// - Returns: The byte offset of the first record in ``buffer``.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when the buffer can't grow to hold them.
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
    ///
    /// ```swift
    /// plan.sceneOffset = try arena.append(scene)
    /// ```
    ///
    /// - Parameter value: The record to copy.
    /// - Returns: The byte offset of the record in ``buffer``.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when the buffer can't grow to hold it.
    func append<Record>(_ value: Record) throws(MetalRendererError) -> Int {
        try append([value])
    }

    /// Takes aligned space for `length` bytes and returns its offset, growing the buffer if it is full.
    ///
    /// - Parameter length: The number of bytes to take.
    /// - Returns: The aligned byte offset of the space.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when the buffer can't grow.
    private func reserve(_ length: Int) throws(MetalRendererError) -> Int {
        let offset = (usedBytes + Self.alignment - 1) / Self.alignment * Self.alignment
        if offset + length > buffer.length { try grow(toFit: offset + length) }
        usedBytes = offset + length
        return offset
    }

    /// Replaces the buffer with one at least `length` bytes long, keeping the bytes used so far.
    ///
    /// The capacity doubles until it fits. The new buffer takes the old one's place in the residency set.
    ///
    /// - Parameter length: The number of bytes the buffer has to hold.
    /// - Throws: ``MetalRendererError/unavailable(_:)`` when the device can't make the larger buffer.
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
