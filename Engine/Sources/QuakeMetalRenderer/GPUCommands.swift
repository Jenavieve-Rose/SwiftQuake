// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Metal
import Synchronization

/// A command buffer being recorded for one frame slot.
///
/// ``GPUCommands/beginFrame(label:)`` makes one when a frame starts, the renderer encodes the frame's passes
/// into ``buffer``, and ``GPUCommands/commit(_:residency:holding:drawable:)`` ends and submits it. The slot
/// says which of the ``FrameSlots/count`` frames in flight owns the buffer.
///
/// ```swift
/// guard let frame = try commands.beginFrame(label: "Frame") else { return }
/// // Encode passes into frame.buffer, then:
/// commands.commit(frame, residency: [residency.prepared], holding: [level], drawable: drawable)
/// ```
struct FrameCommands {
    /// The frame slot the command buffer belongs to, from 0 up to ``FrameSlots/count``.
    let slot: Int

    /// The command buffer that is open for encoding until the frame is committed.
    let buffer: any MTL4CommandBuffer
}

/// The renderer's Metal 4 command queue, and what Metal 4 leaves to the app: command memory for each frame in
/// flight, keeping a frame's resources alive until the GPU is done with them (Metal 4 command buffers retain
/// nothing), and knowing when committed work has finished.
///
/// Every commit signals a shared event with the next number in a running count. ``slots`` compares that
/// event's value with the number each slot is waiting for, which is how a slot learns that the GPU has
/// finished its frame without the CPU ever blocking. Only ``runAndWait(label:residency:_:)`` and
/// ``waitUntilIdle()`` block.
///
/// ```swift
/// let commands = try GPUCommands(device: device)
/// if let frame = try commands.beginFrame(label: "Frame") {
///     // Encode into frame.buffer.
///     commands.commit(frame, residency: [residency.prepared], holding: [], drawable: nil)
/// }
/// commands.waitUntilIdle()
/// ```
@MainActor
final class GPUCommands {
    /// The device the queue and allocators belong to.
    let device: any MTLDevice

    /// The Metal 4 queue that every frame and every waited-for command buffer is committed to.
    let queue: any MTL4CommandQueue

    /// The bookkeeping that says which frame slots are free.
    let slots: FrameSlots

    /// Each slot records into its own allocator, reset only once the slot's previous frame has finished.
    private let allocators: [any MTL4CommandAllocator]

    /// The allocator for ``runAndWait(label:residency:_:)``, which is outside the frame slots.
    private let waitingAllocator: any MTL4CommandAllocator

    /// Signalled with each commit's number once the GPU has finished everything committed up to it.
    private let progress: any MTLSharedEvent

    /// The number of the last progress value that was queued for signalling; 0 before the first commit.
    private var committed: UInt64 = 0
    /// What each slot's last frame read: its command buffer, level, targets and drawable.
    ///
    /// Released when the slot is taken again, which only happens after the GPU has handed it back.
    private var held: [[AnyObject]] = Array(repeating: [], count: FrameSlots.count)

    /// Creates the command queue, one command allocator for each frame slot, and the progress event.
    ///
    /// - Parameter device: The device that supports Metal 4.
    /// - Throws: `MetalRendererError.unavailable` when the device can't make the queue, an allocator or the
    ///   event.
    init(device: any MTLDevice) throws(MetalRendererError) {
        self.device = device
        let descriptor = MTL4CommandQueueDescriptor()
        descriptor.label = "SwiftQuake frames"
        do {
            queue = try device.makeMTL4CommandQueue(descriptor: descriptor)
        } catch {
            throw .unavailable("a Metal 4 command queue: \(error)")
        }
        var allocators: [any MTL4CommandAllocator] = []
        for _ in 0..<FrameSlots.count {
            guard let allocator = device.makeCommandAllocator() else { throw .unavailable("a command allocator") }
            allocators.append(allocator)
        }
        self.allocators = allocators
        guard let waitingAllocator = device.makeCommandAllocator(), let progress = device.makeSharedEvent() else {
            throw .unavailable("a command allocator")
        }
        self.waitingAllocator = waitingAllocator
        self.progress = progress
        slots = FrameSlots(progress: progress)
    }

    /// Takes a free slot and begins its command buffer, or returns `nil` when every slot is still in flight.
    ///
    /// The slot's allocator is reset here, which is safe because a slot is only free once the GPU has finished
    /// its last frame. Whatever the slot held from that frame is released.
    ///
    /// ```swift
    /// guard let frame = try commands.beginFrame(label: "Frame") else { return }
    /// ```
    ///
    /// - Parameter label: The name the command buffer shows in GPU captures.
    /// - Returns: The open command buffer and its slot, or `nil` when the caller should skip this frame.
    /// - Throws: `MetalRendererError.unavailable` when the device can't make a command buffer. The slot is
    ///   given back first.
    func beginFrame(label: String) throws(MetalRendererError) -> FrameCommands? {
        guard let slot = slots.acquire() else { return nil }
        held[slot] = []
        guard let buffer = device.makeCommandBuffer() else {
            slots.abandon(slot)
            throw .unavailable("a command buffer")
        }
        allocators[slot].reset()
        buffer.beginCommandBuffer(allocator: allocators[slot])
        buffer.label = label
        return FrameCommands(slot: slot, buffer: buffer)
    }

    /// Ends and commits a frame, showing `drawable` once it completes.
    ///
    /// The slot comes back when the GPU has signalled the progress value that follows the commit; until then
    /// `holding` stays alive, because Metal 4 command buffers don't retain what they read. The queue waits for
    /// the drawable before the frame runs and signals it afterwards, then the drawable is presented.
    ///
    /// ```swift
    /// commands.commit(frame, residency: [residency.prepared], holding: [level], drawable: drawable)
    /// ```
    ///
    /// - Parameters:
    ///   - frame: The frame that ``beginFrame(label:)`` returned.
    ///   - residency: The sets of allocations the frame reads, each ready for use (see
    ///     ``ResidencyGroup/prepared``).
    ///   - holding: The objects the frame reads, which are kept alive until the GPU has finished it.
    ///   - drawable: The drawable to show once the frame completes, or `nil` for a frame that isn't shown.
    func commit(
        _ frame: FrameCommands, residency: [any MTLResidencySet], holding: [AnyObject], drawable: (any MTLDrawable)?
    ) {
        let buffer = frame.buffer
        buffer.useResidencySets(residency)
        buffer.endCommandBuffer()
        if let drawable { queue.waitForDrawable(drawable) }
        queue.commit([buffer], options: nil)
        if let drawable {
            queue.signalDrawable(drawable)
            drawable.present()
        }
        slots.committed(frame.slot, finishingAt: signalProgress())
        held[frame.slot] = [buffer] + holding + (drawable.map { [$0] } ?? [])
    }

    /// Records, commits and waits for a command buffer outside the frame slots.
    ///
    /// Only read-backs and probes use it; frames never wait on the GPU. It blocks the calling thread until
    /// Metal's feedback handler reports that the buffer has finished.
    ///
    /// ```swift
    /// try commands.runAndWait(label: "Read-back", residency: [buffers.prepared]) { buffer in
    ///     // Encode the copies into buffer.
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - label: The name the command buffer shows in GPU captures.
    ///   - residency: The sets of allocations the command buffer reads, each ready for use.
    ///   - encode: Called once with the open command buffer. If it throws, the buffer is ended without being
    ///     committed and the error is passed on.
    /// - Throws: `MetalRendererError.unavailable` when there is no command buffer to make, the error from
    ///   `encode`, or `MetalRendererError.commandFailed` when the GPU reports an error.
    func runAndWait(
        label: String, residency: [any MTLResidencySet],
        _ encode: (any MTL4CommandBuffer) throws(MetalRendererError) -> Void
    ) throws(MetalRendererError) {
        guard let buffer = device.makeCommandBuffer() else {
            throw .unavailable("a \(label.lowercased()) command buffer")
        }
        waitingAllocator.reset()
        buffer.beginCommandBuffer(allocator: waitingAllocator)
        buffer.label = label
        do {
            try encode(buffer)
        } catch {
            buffer.endCommandBuffer()
            throw error
        }
        buffer.useResidencySets(residency)
        buffer.endCommandBuffer()
        let feedback = CommitFeedback()
        let options = MTL4CommitOptions()
        options.addFeedbackHandler { result in feedback.finish(result.error) }
        queue.commit([buffer], options: options)
        _ = signalProgress()
        if let error = feedback.wait() { throw .commandFailed(error) }
    }

    /// Blocks until everything committed so far has finished, which frees every slot.
    func waitUntilIdle() {
        _ = progress.wait(untilSignaledValue: committed, timeoutMS: 10_000)
        held = Array(repeating: [], count: FrameSlots.count)
    }

    /// Signals the next progress value after everything committed so far, and returns it.
    ///
    /// - Returns: The progress value that the GPU signals once the work committed so far has finished.
    private func signalProgress() -> UInt64 {
        committed += 1
        queue.signalEvent(progress, value: committed)
        return committed
    }
}

/// The outcome of one waited-for commit, delivered on Metal's feedback queue.
///
/// ``GPUCommands/runAndWait(label:residency:_:)`` gives ``finish(_:)`` to Metal as a feedback handler and
/// then calls ``wait()`` on the calling thread, which turns the callback into a blocking call.
private final class CommitFeedback: Sendable {
    /// The description of the GPU's error, or `nil` when the commit succeeded.
    private let failure = Mutex<String?>(nil)

    /// Signalled by ``finish(_:)`` to release the thread that is in ``wait()``.
    private let done = DispatchSemaphore(value: 0)

    /// Records the commit's result and wakes ``wait()``.
    ///
    /// - Parameter error: The error Metal reported for the commit, or `nil` when it succeeded.
    func finish(_ error: (any Error)?) {
        if let error { failure.withLock { $0 = "\(error)" } }
        done.signal()
    }

    /// Waits for ``finish(_:)`` and returns the GPU's error, if any.
    ///
    /// - Returns: The description of the error, or `nil` when the commit succeeded.
    func wait() -> String? {
        done.wait()
        return failure.withLock { $0 }
    }
}

/// Allocations the GPU must keep resident for the command buffers that read them.
///
/// Metal 4 makes residency the app's job: each owner of GPU memory (the renderer, a level, the scene targets)
/// keeps a set, and every command buffer names the sets it reads.
///
/// Add allocations as they are created and remove them when they are released, then pass ``prepared`` in the
/// `residency` list of each command buffer that reads them. Changes only take effect when ``prepared``
/// commits them.
///
/// ```swift
/// let residency = try ResidencyGroup(device: device, label: "Level")
/// residency.add([vertices, indices])
/// commands.commit(frame, residency: [residency.prepared], holding: [], drawable: nil)
/// ```
final class ResidencyGroup {
    /// The Metal residency set that holds the allocations.
    private let set: any MTLResidencySet

    /// A Boolean value that indicates whether allocations were added or removed since the set was last
    /// committed.
    private var hasChanges = false

    /// Creates an empty residency set.
    ///
    /// - Parameters:
    ///   - device: The device that owns the allocations.
    ///   - label: The name the set shows in GPU captures; it also appears in the error message.
    /// - Throws: `MetalRendererError.unavailable` when the device can't make a residency set.
    init(device: any MTLDevice, label: String) throws(MetalRendererError) {
        let descriptor = MTLResidencySetDescriptor()
        descriptor.label = label
        do {
            set = try device.makeResidencySet(descriptor: descriptor)
        } catch {
            throw .unavailable("a residency set for \(label.lowercased()): \(error)")
        }
    }

    /// Adds allocations to the set, to take effect at the next ``prepared``.
    ///
    /// - Parameter allocations: The buffers, textures or other allocations to keep resident.
    func add(_ allocations: [any MTLAllocation]) {
        for allocation in allocations { set.addAllocation(allocation) }
        hasChanges = true
    }

    /// Removes an allocation from the set, to take effect at the next ``prepared``.
    ///
    /// - Parameter allocation: The allocation to stop keeping resident.
    func remove(_ allocation: any MTLAllocation) {
        set.removeAllocation(allocation)
        hasChanges = true
    }

    /// The set with every change committed, ready for a command buffer to use.
    ///
    /// Reading it commits the set if anything changed since the last read; otherwise it is free.
    var prepared: any MTLResidencySet {
        if hasChanges {
            set.commit()
            hasChanges = false
        }
        return set
    }
}

extension MTL4ArgumentTable {
    /// Binds `buffer`, starting `offset` bytes in, to `[[buffer(index)]]`.
    ///
    /// ```swift
    /// vertexArguments.bind(uniforms, offset: drawIndex * stride, at: 0)
    /// ```
    ///
    /// - Parameters:
    ///   - buffer: The buffer to bind.
    ///   - offset: The distance in bytes from the start of `buffer` to the first byte the shader reads.
    ///   - index: The shader's buffer slot.
    func bind(_ buffer: any MTLBuffer, offset: Int = 0, at index: Int) {
        setAddress(buffer.gpuAddress + UInt64(offset), index: index)
    }

    /// Binds `texture` to `[[texture(index)]]`.
    ///
    /// - Parameters:
    ///   - texture: The texture to bind.
    ///   - index: The shader's texture slot.
    func bind(_ texture: any MTLTexture, at index: Int) {
        setTexture(texture.gpuResourceID, index: index)
    }
}

extension MTLDevice {
    /// Returns an argument table with room for `buffers` buffers and `textures` textures.
    ///
    /// ```swift
    /// let fragmentArguments = try device.makeArgumentTable(buffers: 12, textures: 2, label: "Fragment arguments")
    /// ```
    ///
    /// - Parameters:
    ///   - buffers: The number of buffer slots the table binds.
    ///   - textures: The number of texture slots the table binds.
    ///   - label: The name the table shows in GPU captures; it also appears in the error message.
    /// - Returns: The new table.
    /// - Throws: `MetalRendererError.unavailable` when the device can't make the table.
    func makeArgumentTable(buffers: Int, textures: Int, label: String) throws(MetalRendererError)
        -> any MTL4ArgumentTable
    {
        let descriptor = MTL4ArgumentTableDescriptor()
        descriptor.maxBufferBindCount = buffers
        descriptor.maxTextureBindCount = textures
        descriptor.label = label
        do {
            return try makeArgumentTable(descriptor: descriptor)
        } catch {
            throw .unavailable("an argument table for \(label.lowercased()): \(error)")
        }
    }
}
