// SPDX-License-Identifier: GPL-2.0-or-later
// Formats and record sizes from id Software's WinQuake bspfile.h and vkQuake 1.37's bspfile.h (BSPVERSION,
// BSP2VERSION_2PSB, BSP2VERSION_BSP2 and the ds*, dl1* and dl2* records).
import QuakeFoundation

/// The on-disk layouts of a `.bsp` file. Every layout decodes into the same in-memory types.
public enum BSPFormat: String, Sendable, CaseIterable {
    /// Version 29, WinQuake's: 16-bit node children, bounds, mark surfaces and edges.
    case bsp29
    /// `2PSB`, the first BSP2 revision: 32-bit indices, 16-bit bounds.
    case bsp2rmq = "2PSB"
    /// `BSP2`: 32-bit indices and floating-point bounds.
    case bsp2 = "BSP2"

    /// The format a file's first four bytes name, or `nil` for any other version (Quake64 is Phase 21's).
    public init?(header: some Collection<UInt8>) {
        let bytes = Array(header.prefix(4))
        guard bytes.count == 4 else { return nil }
        switch bytes {
        case [29, 0, 0, 0]: self = .bsp29
        case Array("2PSB".utf8): self = .bsp2rmq
        case Array("BSP2".utf8): self = .bsp2
        default: return nil
        }
    }

    /// What a header that names no known format holds, for error messages: the four characters or the number.
    static func describe(header: some Collection<UInt8>) -> String {
        let bytes = Array(header.prefix(4))
        if bytes.count == 4, bytes.allSatisfy({ (0x20...0x7e).contains($0) }) {
            return String(decoding: bytes, as: UTF8.self)
        }
        let number = bytes.reversed().reduce(Int64(0)) { $0 << 8 | Int64($1) }
        return "version \(number)"
    }

    /// Whether node and leaf bounds, mark surfaces, node children, faces and edges are 32-bit.
    var hasWideIndices: Bool { self != .bsp29 }

    func recordSize(of lump: BSPMap.Lump) -> Int {
        switch (lump, self) {
        case (.entities, _), (.textures, _), (.visibility, _), (.lighting, _): 1
        case (.planes, _): 20
        case (.vertices, _): 12
        case (.textureInfo, _): 40
        case (.surfaceEdges, _): 4
        case (.models, _): 64
        case (.nodes, .bsp29): 24
        case (.nodes, .bsp2rmq): 32
        case (.nodes, .bsp2): 44
        case (.leaves, .bsp29): 28
        case (.leaves, .bsp2rmq): 32
        case (.leaves, .bsp2): 44
        case (.faces, .bsp29): 20
        case (.faces, _): 28
        case (.clipNodes, .bsp29): 8
        case (.clipNodes, _): 12
        case (.markSurfaces, .bsp29): 2
        case (.markSurfaces, _): 4
        case (.edges, .bsp29): 4
        case (.edges, _): 8
        }
    }
}
