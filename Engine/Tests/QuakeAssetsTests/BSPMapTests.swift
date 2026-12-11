// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeFoundation
import QuakeTestSupport
import Testing

@Suite("BSP maps")
struct BSPMapTests {
    /// Header offsets of the lumps these tests patch.
    private enum HeaderField {
        static func offset(ofLump index: Int) -> Int { 4 + 8 * index }
        static func length(ofLump index: Int) -> Int { 8 + 8 * index }
        static let textures = 2, visibility = 4, nodes = 5, clipNodes = 9, leaves = 10, surfaceEdges = 13
    }

    private static func room() throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "room", withExtension: "bsp", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    @Test("The reference room decodes entities, faces, leaves and contents")
    func roomGeometry() throws {
        var bytes = try Self.room()
        let leavesOffset = bytes.int32(at: HeaderField.offset(ofLump: HeaderField.leaves))
        // The retail pickup models store visibility offset zero for solid leaf zero.
        bytes.overwrite(Int32(0), at: leavesOffset + 4)
        let map = try BSPMap(data: bytes, file: "room.bsp")

        #expect(map.entities.first?.className == "worldspawn")
        #expect(try map.potentiallyVisibleSet(fromLeaf: 0).bits == [255])
        #expect(try map.potentiallyVisibleSet(fromLeaf: 1).bits == [255])
        #expect(try map.contents(at: [0, 0, 48]) == .empty)
        #expect(try map.contents(at: [64, 0, 8]) == .solid)
        #expect(map.leafIndex(containing: [0, 0, 48]) > 0)
        #expect(map.surfaceExtents.count == map.faces.count)
        for face in map.faces {
            let count = face.lightStyleCount
            #expect((count..<4).allSatisfy { face.lightStyles[$0] == BSPMap.Face.unusedLightStyle })
        }
        #expect(map.leaves.allSatisfy { $0.ambientLevels.elements.count == 4 })
        #expect(
            map.textures.compactMap { $0 }.allSatisfy { texture in
                (0..<4).allSatisfy { texture.mipLevels[$0].count == (texture.width >> $0) * (texture.height >> $0) }
            })

        for faceIndex in map.faces.indices {
            let vertexIndices = map.vertexIndices(ofFace: faceIndex)
            let bounds = map.bounds(ofFace: faceIndex)
            #expect(vertexIndices.count >= 3)
            #expect(vertexIndices.allSatisfy { bounds.contains(map.vertices[$0]) })
        }
    }

    @Test("Visibility rows are run-length decoded and validated at load")
    func visibilityRows() throws {
        var bytes = try Self.room()
        let leavesOffset = bytes.int32(at: HeaderField.offset(ofLump: HeaderField.leaves))
        bytes.overwrite(Int32(0), at: leavesOffset + 4)
        // One compressed row for leaf 1: a zero run of length 1.
        bytes.overwrite(Int32(bytes.count), at: HeaderField.offset(ofLump: HeaderField.visibility))
        bytes.overwrite(Int32(2), at: HeaderField.length(ofLump: HeaderField.visibility))
        bytes.overwrite(Int32(0), at: leavesOffset + 28 + 4)
        bytes.append(contentsOf: [0, 1])
        let map = try BSPMap(data: bytes, file: "room.bsp")
        #expect(try map.potentiallyVisibleSet(fromLeaf: 1).bits == [0])
        #expect(try !map.potentiallyVisibleSet(fromLeaf: 1).contains(leaf: 1))

        for badRunLength: UInt8 in [0, 2] {
            bytes[bytes.count - 1] = badRunLength
            expectMalformed(file: "room.bsp", section: "visibility") { try BSPMap(data: bytes, file: "room.bsp") }
        }
        bytes.overwrite(Int32(1), at: HeaderField.length(ofLump: HeaderField.visibility))
        expectMalformed(file: "room.bsp", section: "visibility") { try BSPMap(data: bytes, file: "room.bsp") }
    }

    @Test(
        "Corrupt lumps and indices are reported with their lump and the offset of the bad value",
        arguments: [
            (field: "planes length", section: "planes"),
            (field: "faces offset", section: "faces"),
            (field: "first surface edge", section: "surfedges"),
            (field: "first clip node plane", section: "clipnodes"),
            (field: "first texture offset", section: "textures"),
            (field: "node cycle", section: "nodes"),
        ])
    func corruptLumps(field: String, section: String) throws {
        let good = try Self.room()
        var bytes = good
        let badValueOffset: Int
        switch field {
        case "planes length":
            // A partial record is reported at the start of the lump.
            bytes.overwrite(Int32(19), at: HeaderField.length(ofLump: 1))
            badValueOffset = good.int32(at: HeaderField.offset(ofLump: 1))
        case "faces offset":
            // A lump range outside the file is reported at its header entry.
            badValueOffset = HeaderField.offset(ofLump: 7)
            bytes.overwrite(Int32.max, at: badValueOffset)
        case "first surface edge":
            badValueOffset = good.int32(at: HeaderField.offset(ofLump: HeaderField.surfaceEdges))
            bytes.overwrite(Int32.min, at: badValueOffset)
        case "first clip node plane":
            badValueOffset = good.int32(at: HeaderField.offset(ofLump: HeaderField.clipNodes))
            bytes.overwrite(Int32.max, at: badValueOffset)
        case "first texture offset":
            badValueOffset = good.int32(at: HeaderField.offset(ofLump: HeaderField.textures)) + 4
            bytes.overwrite(Int32(1), at: badValueOffset)
        default:
            // Node 0's front child points back at node 0; the cycle is reported at the node.
            badValueOffset = good.int32(at: HeaderField.offset(ofLump: HeaderField.nodes))
            bytes.overwrite(Int16(0), at: badValueOffset + 4)
        }
        expectMalformed(file: "broken.bsp", section: section, offset: badValueOffset) {
            try BSPMap(data: bytes, file: "broken.bsp")
        }
    }

    @Test("An empty file is rejected")
    func emptyFile() {
        expectMalformed(file: "empty.bsp") { try BSPMap(data: Data(), file: "empty.bsp") }
    }

    @Test(
        "Retail levels decode with the expected sizes",
        .tags(.retailData), .enabled(if: RetailData.isAvailable, "needs Game Files/id1"),
        arguments: [
            (name: "e1m1", faces: 5516, leaves: 1531, models: 58),
            (name: "start", faces: 5556, leaves: 1568, models: 55),
            (name: "e3m5", faces: 7078, leaves: 1841, models: 61),
            (name: "end", faces: 2609, leaves: 624, models: 48),
        ])
    func retailLevel(name: String, faces: Int, leaves: Int, models: Int) throws {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        let map = try assets.map(named: name)
        #expect(map.faces.count == faces)
        #expect(map.leaves.count == leaves)
        #expect(map.submodels.count == models)
        #expect(map.entities.first?.className == "worldspawn")
        let start = try #require(map.entities.first { $0.className == "info_player_start" }?["origin"])
        let origin = SIMD3<Float>(start.split(separator: " ").compactMap { Float($0) }.prefix(3))
        #expect(try map.contents(at: origin) == .empty, "The player starts in open space")
        #expect(map.lightLevel(at: origin, styleValues: Array(repeating: 256, count: 64)) > 0)
    }

    @Test("Entity text keeps bytes of 0x80 and above, one scalar each, as Quake's 8-bit text does")
    func highBitEntityText() throws {
        let text = Array("{ \"message\" \"".utf8) + [0xd3, 0xe5, 0xa0, 0x41] + Array("\" }".utf8)
        let value = try #require(BSPMap.Entity.blocks(in: text, file: "test.ent").first?.fields.first?.value)
        #expect(value.unicodeScalars.map(\.value) == [0xd3, 0xe5, 0xa0, 0x41])
    }
}
