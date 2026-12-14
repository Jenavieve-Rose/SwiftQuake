// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Metal

/// Records the GPU work of a stretch of frames into a `.gputrace` document that Xcode opens and replays.
///
/// Capturing outside Xcode needs the `MTL_CAPTURE_ENABLED=1` environment variable; `isSupported` says
/// whether this process may capture.
///
/// The type has no values; it only groups the two static members.
///
/// ```swift
/// if GPUFrameCapture.isSupported {
///     try GPUFrameCapture.capture(queue: display.metal.queue, to: url) { try renderFrames() }
/// }
/// ```
public enum GPUFrameCapture {
    /// A Boolean value that indicates whether this process can record a GPU trace document.
    public static var isSupported: Bool {
        MTLCaptureManager.shared().supportsDestination(.gpuTraceDocument)
    }

    /// Captures the GPU work committed on `queue`'s device while `body` runs, into a document at `url`.
    ///
    /// The capture stops when `body` returns or throws.
    ///
    /// - Parameters:
    ///   - queue: The queue whose device is captured.
    ///   - url: Where to write the `.gputrace` document.
    ///   - body: Called once, after the capture starts; it should commit the frames to record.
    /// - Throws: `MetalRendererError.unavailable` when the capture can't start, or whatever `body` throws.
    @MainActor
    public static func capture(queue: any MTL4CommandQueue, to url: URL, _ body: () throws -> Void) throws {
        let manager = MTLCaptureManager.shared()
        let descriptor = MTLCaptureDescriptor()
        descriptor.captureObject = queue.device
        descriptor.destination = .gpuTraceDocument
        descriptor.outputURL = url
        do {
            try manager.startCapture(with: descriptor)
        } catch {
            throw MetalRendererError.unavailable("a GPU capture: \(error.localizedDescription)")
        }
        defer { manager.stopCapture() }
        try body()
    }
}
