// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Metal
import Synchronization

/// A command buffer being recorded for one frame slot.
struct FrameCommands {
    let slot: Int
    let buffer: any MTL4CommandBuffer
}

/// The renderer's Metal 4 command queue, and what Metal 4 leaves to the app: command memory for each frame in
/// flight, keeping a frame's resources alive until the GPU is done with them (Metal 4 command buffers retain
/// nothing), and knowing when committed work has finished.
@MainActor
final class GPUCommands {
    let device: any MTLDevice
    let queue: any MTL4CommandQueue
    let slots: FrameSlots
    /// Each slot records into its own allocator, reset only once the slot's previous frame has finished.
    private let allocators: [any MTL4CommandAllocator]
    private let waitingAllocator: any MTL4CommandAllocator
    /// Signalled with each commit's number once the GPU has finished everything committed up to it.
    private let progress: any MTLSharedEvent
    private var committed: UInt64 = 0
    /// What each slot's last frame read: its command buffer, level, targets and drawable. Released when the
    /// slot is taken again, which only happens after the GPU has handed it back.
    private var held: [[AnyObject]] = Array(repeating: [], count: FrameSlots.count)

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

    /// Takes a free slot and begins its command buffer, or returns nil when every slot is still in flight.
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

    /// Ends and commits a frame, showing `drawable` once it completes. The slot comes back when the GPU has
    /// signalled the progress value that follows it; until then `holding` stays alive.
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

    /// Records, commits and waits for a command buffer outside the frame slots. Only read-backs and probes
    /// use it; frames never wait on the GPU.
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
    private func signalProgress() -> UInt64 {
        committed += 1
        queue.signalEvent(progress, value: committed)
        return committed
    }
}

/// The outcome of one waited-for commit, delivered on Metal's feedback queue.
private final class CommitFeedback: Sendable {
    private let failure = Mutex<String?>(nil)
    private let done = DispatchSemaphore(value: 0)

    func finish(_ error: (any Error)?) {
        if let error { failure.withLock { $0 = "\(error)" } }
        done.signal()
    }

    /// Waits for `finish` and returns the GPU's error, if any.
    func wait() -> String? {
        done.wait()
        return failure.withLock { $0 }
    }
}

/// Allocations the GPU must keep resident for the command buffers that read them. Metal 4 makes residency the
/// app's job: each owner of GPU memory (the renderer, a level, the scene targets) keeps a set, and every
/// command buffer names the sets it reads.
final class ResidencyGroup {
    private let set: any MTLResidencySet
    private var hasChanges = false

    init(device: any MTLDevice, label: String) throws(MetalRendererError) {
        let descriptor = MTLResidencySetDescriptor()
        descriptor.label = label
        do {
            set = try device.makeResidencySet(descriptor: descriptor)
        } catch {
            throw .unavailable("a residency set for \(label.lowercased()): \(error)")
        }
    }

    func add(_ allocations: [any MTLAllocation]) {
        for allocation in allocations { set.addAllocation(allocation) }
        hasChanges = true
    }

    func remove(_ allocation: any MTLAllocation) {
        set.removeAllocation(allocation)
        hasChanges = true
    }

    /// The set with every change committed, ready for a command buffer to use.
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
    func bind(_ buffer: any MTLBuffer, offset: Int = 0, at index: Int) {
        setAddress(buffer.gpuAddress + UInt64(offset), index: index)
    }

    /// Binds `texture` to `[[texture(index)]]`.
    func bind(_ texture: any MTLTexture, at index: Int) {
        setTexture(texture.gpuResourceID, index: index)
    }
}

extension MTLDevice {
    /// An argument table with room for `buffers` buffers and `textures` textures.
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
