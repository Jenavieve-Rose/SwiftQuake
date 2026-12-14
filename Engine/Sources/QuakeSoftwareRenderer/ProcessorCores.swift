// SPDX-License-Identifier: GPL-2.0-or-later
import Darwin
import Dispatch
import Foundation

/// The Mac's processor cores, for sizing the software renderer's bands.
///
/// The namespace answers how many cores to split a frame across (``performance``) and runs work across them
/// (``map(_:_:)``). It has no instances.
///
/// ```swift
/// let bands = ScreenBand.bands(for: rows)
/// let counts = ProcessorCores.map(bands) { $0.count }
/// ```
enum ProcessorCores {
    /// The performance cores (`hw.perflevel0.physicalcpu`), or every active core where the system does not
    /// say.
    ///
    /// The bands run at the frame's priority, which macOS keeps on these cores.
    static let performance: Int = {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nil, 0) == 0, count > 0 else {
            return ProcessInfo.processInfo.activeProcessorCount
        }
        return Int(count)
    }()

    /// Returns `transform` applied to every item at once across the cores, the results in the items' order.
    ///
    /// The call returns when every item is done. With one item or none it runs on the calling thread without
    /// dispatching. The iterations run with `DispatchQueue.concurrentPerform`, so `transform` must be safe to
    /// call from several threads at once.
    ///
    /// ```swift
    /// let pixels = ProcessorCores.map(builds.map(\.build)) { $0.pixels() }
    /// ```
    ///
    /// - Parameters:
    ///   - items: The values to transform.
    ///   - transform: Called once for each item, possibly on a different thread each time, with that item.
    ///     Returns the item's result.
    /// - Returns: The results, one for each item, in the same order as `items`.
    static func map<Item: Sendable, Result>(_ items: [Item], _ transform: @Sendable (Item) -> Result) -> [Result] {
        guard items.count > 1 else { return items.map(transform) }
        var results = [Result?](repeating: nil, count: items.count)
        results.withUnsafeMutableBufferPointer { buffer in
            let slots = ResultSlots(buffer: buffer)
            withoutActuallyEscaping(transform) { transform in
                let work: @Sendable (Int) -> Void = { index in slots.buffer[index] = transform(items[index]) }
                DispatchQueue.concurrentPerform(iterations: items.count, execute: work)
            }
        }
        return results.compactMap { $0 }
    }
}

/// The result buffer `ProcessorCores.map` shares among its tasks; each writes only its own slot.
///
/// The buffer pointer isn't `Sendable`, so the struct promises it is safe: every task writes a different
/// index, and `map` reads the buffer only after all tasks have finished.
private struct ResultSlots<Result>: @unchecked Sendable {
    /// One optional slot for each item, `nil` until its task stores a result.
    let buffer: UnsafeMutableBufferPointer<Result?>
}
