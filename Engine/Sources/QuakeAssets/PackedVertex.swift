// SPDX-License-Identifier: GPL-2.0-or-later
// Layout from id Software's WinQuake modelgen.h (trivertx_t).
import QuakeFoundation

/// A vertex of an alias model as the file stores it: a byte for each axis and an index into Quake's
/// table of normals.
///
/// An ``AliasModel/Pose`` holds one of these for each vertex. A position becomes a point in the model's
/// own space as `scale * position + origin`, with the model's ``AliasModel/scale`` and
/// ``AliasModel/origin``. The same record also stores the bounds of a pose or a frame, where only the
/// position means anything.
///
/// ```swift
/// let point = model.scale * SIMD3<Float>(vertex.position) + model.origin
/// ```
public struct PackedVertex: Sendable, Equatable {
    /// The number of entries in Quake's precomputed normal table (`anorms.h`).
    public static let normalCount: UInt8 = 162

    /// The vertex's position on each axis, from 0 to 255, before the model's scale and origin apply.
    public let position: SIMD3<UInt8>

    /// The index of the vertex's normal in Quake's normal table.
    ///
    /// The index is below ``normalCount`` in every vertex of a decoded pose. It means nothing in the
    /// bounds of a pose or a frame.
    public let normalIndex: UInt8

    /// Creates a packed vertex from a position and a normal index.
    ///
    /// - Parameters:
    ///   - position: The position on each axis, from 0 to 255.
    ///   - normalIndex: The index of the normal in Quake's normal table. The initializer doesn't check
    ///     it against ``normalCount``.
    public init(position: SIMD3<UInt8>, normalIndex: UInt8) {
        self.position = position
        self.normalIndex = normalIndex
    }
}

extension BinaryReader {
    /// Reads a four-byte packed vertex: the x, y and z bytes, then the normal index.
    ///
    /// - Returns: The vertex. Its normal index is as stored and isn't checked.
    /// - Throws: `MalformedDataError` when fewer than four bytes remain.
    mutating func readPackedVertex() throws -> PackedVertex {
        let position = SIMD3(try readByte(), try readByte(), try readByte())
        return PackedVertex(position: position, normalIndex: try readByte())
    }
}
