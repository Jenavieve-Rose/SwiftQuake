// SPDX-License-Identifier: GPL-2.0-or-later
// Layout from id Software's WinQuake modelgen.h (trivertx_t).
import QuakeFoundation

/// An alias model vertex as stored: a byte per axis and an index into Quake's normal table.
///
/// A position becomes model space as `scale * position + origin`, using the model's header values.
public struct PackedVertex: Sendable, Equatable {
    /// The number of entries in Quake's precomputed normal table (`anorms.h`).
    public static let normalCount: UInt8 = 162

    public let position: SIMD3<UInt8>
    /// An index into the normal table, below `normalCount` in vertices; meaningless in bounds.
    public let normalIndex: UInt8

    public init(position: SIMD3<UInt8>, normalIndex: UInt8) {
        self.position = position
        self.normalIndex = normalIndex
    }
}

extension BinaryReader {
    mutating func readPackedVertex() throws -> PackedVertex {
        let position = SIMD3(try readByte(), try readByte(), try readByte())
        return PackedVertex(position: position, normalIndex: try readByte())
    }
}
