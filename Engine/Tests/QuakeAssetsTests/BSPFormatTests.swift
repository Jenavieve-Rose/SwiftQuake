// SPDX-License-Identifier: GPL-2.0-or-later
// 2.0 chunk 12.2 and test T12.3: the wide BSP formats decode to the same map as BSP29, only in the extended profile,
// and malformed wide files are reported with the file, the lump and the offset of the bad value.
import Foundation
import QuakeAssets
import QuakeFoundation
import Testing

@Suite("BSP formats")
struct BSPFormatTests {
    private static func room() throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "room", withExtension: "bsp", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    @Test("2PSB and BSP2 decode to the same map as BSP29", arguments: WideBSP.allCases)
    func sameMap(format: WideBSP) throws {
        let narrowBytes = try Self.room()
        let narrow = try BSPMap(data: narrowBytes, file: "room.bsp", profile: .extended)
        let wide = try BSPMap(data: format.widen(narrowBytes), file: "room.bsp", profile: .extended)
        #expect(narrow.format == .bsp29)
        #expect(wide.format.rawValue == format.rawValue)
        #expect(wide.entities == narrow.entities)
        #expect(wide.planes == narrow.planes)
        #expect(wide.textures == narrow.textures)
        #expect(wide.vertices == narrow.vertices)
        #expect(wide.visibility == narrow.visibility)
        #expect(wide.nodes == narrow.nodes)
        #expect(wide.textureInfo == narrow.textureInfo)
        #expect(wide.faces == narrow.faces)
        #expect(wide.surfaceExtents == narrow.surfaceExtents)
        #expect(wide.lighting == narrow.lighting)
        #expect(wide.clipNodes == narrow.clipNodes)
        #expect(wide.leaves == narrow.leaves)
        #expect(wide.markSurfaces == narrow.markSurfaces)
        #expect(wide.edges == narrow.edges)
        #expect(wide.surfaceEdges == narrow.surfaceEdges)
        #expect(wide.submodels == narrow.submodels)
    }

    @Test("The classic profile reads BSP29 only", arguments: WideBSP.allCases)
    func classicRefusesWideFormats(format: WideBSP) throws {
        let bytes = format.widen(try Self.room())
        expectMalformed(file: "wide.bsp", section: "header", offset: 0) {
            try BSPMap(data: bytes, file: "wide.bsp", profile: .classic)
        }
        var unknown = bytes
        unknown.overwrite(Int32(30), at: 0)
        expectMalformed(file: "wide.bsp", section: "header", offset: 0) {
            try BSPMap(data: unknown, file: "wide.bsp", profile: .extended)
        }
    }

    /// Where each corruption is written, relative to its lump, and the lump the error must name.
    private static let corruptions: [(field: String, lump: Int, section: String)] = [
        ("truncated faces", WideBSP.Lump.faces, "faces"),
        ("face edge count", WideBSP.Lump.faces, "faces"),
        ("node child", WideBSP.Lump.nodes, "nodes"),
        ("clip node child", WideBSP.Lump.clipNodes, "clipnodes"),
        ("leaf mark surfaces", WideBSP.Lump.leaves, "leaves"),
        ("mark surface", WideBSP.Lump.markSurfaces, "marksurfaces"),
        ("edge vertex", WideBSP.Lump.edges, "edges"),
    ]

    @Test("Malformed wide files name the file, the lump and the offset", arguments: WideBSP.allCases)
    func malformed(format: WideBSP) throws {
        let good = format.widen(try Self.room())
        for corruption in Self.corruptions {
            var bytes = good
            let lumpStart = good.int32(at: 4 + 8 * corruption.lump)
            switch corruption.field {
            case "truncated faces":
                // A partial record is reported at the start of the lump.
                let length = 8 + 8 * corruption.lump
                bytes.overwrite(Int32(good.int32(at: length) - 1), at: length)
            case "face edge count": bytes.overwrite(Int32.max, at: lumpStart + 12)
            case "node child": bytes.overwrite(Int32(1 << 30), at: lumpStart + 4)
            case "clip node child": bytes.overwrite(Int32(1 << 30), at: lumpStart + 4)
            case "leaf mark surfaces":
                let field = format == .bsp2 ? 32 : 20
                bytes.overwrite(UInt32.max, at: lumpStart + field)
            case "mark surface": bytes.overwrite(UInt32.max, at: lumpStart)
            default: bytes.overwrite(UInt32(1 << 30), at: lumpStart)
            }
            expectMalformed(file: "broken.bsp", section: corruption.section, offset: lumpStart) {
                try BSPMap(data: bytes, file: "broken.bsp", profile: .extended)
            }
        }
    }

    @Test("A nonfinite BSP2 bound is reported at the float")
    func nonfiniteBound() throws {
        var bytes = WideBSP.bsp2.widen(try Self.room())
        let leafBounds = bytes.int32(at: 4 + 8 * WideBSP.Lump.leaves) + 8
        bytes.overwrite(Float.infinity.bitPattern, at: leafBounds)
        expectMalformed(file: "broken.bsp", section: "leaves", offset: leafBounds) {
            try BSPMap(data: bytes, file: "broken.bsp", profile: .extended)
        }
    }
}
