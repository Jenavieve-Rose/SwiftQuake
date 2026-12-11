// SPDX-License-Identifier: GPL-2.0-or-later
import Darwin
import Dispatch
import Foundation

/// The Mac's processor cores, for sizing the software renderer's bands.
enum ProcessorCores {
    /// The performance cores (`hw.perflevel0.physicalcpu`), or every active core where the system does not
    /// say. The bands run at the frame's priority, which macOS keeps on these cores.
    static let performance: Int = {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nil, 0) == 0, count > 0 else {
            return ProcessInfo.processInfo.activeProcessorCount
        }
        return Int(count)
    }()

    /// `transform` applied to every item at once across the cores, the results in the items' order.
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
private struct ResultSlots<Result>: @unchecked Sendable {
    let buffer: UnsafeMutableBufferPointer<Result?>
}
