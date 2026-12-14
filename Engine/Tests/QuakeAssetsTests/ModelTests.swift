// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeTestSupport
import Testing

@Suite("Alias and sprite models")
struct ModelTests {
    /// A one-skin, three-vertex model with a two-image skin group and a two-pose frame group.
    private static func groupedAliasModel() -> (data: Data, triangleOffset: Int) {
        var mdl = ByteBuilder()
        mdl.append(signature: "IDPO")
        mdl.append(Int32(6))
        for value: Float in [1, 1, 1, 0, 0, 0, 16, 0, 0, 8] { mdl.append(value) }
        for value: Int32 in [1, 4, 1, 3, 1, 1, 0, 8] { mdl.append(value) }
        mdl.append(Float(1))
        // Skin group: two 4 × 1 images ending at 0.1 s and 0.3 s.
        mdl.append(Int32(1))
        mdl.append(Int32(2))
        mdl.append(Float(0.1))
        mdl.append(Float(0.3))
        mdl.append(bytes: 0..<8)
        // Texture coordinates; the first vertex is on the seam.
        for value: Int32 in [32, 0, 0, 0, 1, 0, 0, 2, 0] { mdl.append(value) }
        let triangleOffset = mdl.count
        for value: Int32 in [0, 0, 1, 2] { mdl.append(value) }
        // Frame group with two poses.
        mdl.append(Int32(1))
        mdl.append(Int32(2))
        mdl.append(bytes: repeatElement(0, count: 8))
        mdl.append(Float(0.1))
        mdl.append(Float(0.4))
        for name in ["first", "second"] {
            mdl.append(bytes: repeatElement(0, count: 8))
            mdl.append(name, paddedTo: 16)
            mdl.append(bytes: [0, 0, 0, 0, 1, 0, 0, 4, 0, 1, 0, 161])
        }
        return (mdl.data, triangleOffset)
    }

    @Test("Alias models decode skin groups, seams and pose groups")
    func aliasGroups() throws {
        let (data, triangleOffset) = Self.groupedAliasModel()
        let model = try AliasModel(data: data, file: "group.mdl")
        #expect(model.textureCoordinates[0].isOnSeam)
        #expect(!model.triangles[0].facesFront)
        #expect(model.skins[0].elements[1] == [4, 5, 6, 7])
        #expect(model.skins[0].element(at: 0.2) == [4, 5, 6, 7])
        #expect(model.skins[0].element(at: 0.35) == [0, 1, 2, 3], "Groups loop over their total length")
        guard case .sequence(let poses) = model.frames[0].poses else {
            Issue.record("Expected a pose group")
            return
        }
        #expect(poses.map(\.endTime) == [0.1, 0.4])
        #expect(poses.map(\.element.name) == ["first", "second"])
        #expect(poses[1].element.vertices[2] == PackedVertex(position: [0, 1, 0], normalIndex: 161))

        expectMalformed(file: "group.mdl") { try AliasModel(data: data.dropLast(), file: "group.mdl") }
        var outOfRange = data
        outOfRange.overwrite(Int32(3), at: triangleOffset + 4)
        expectMalformed(file: "group.mdl") { try AliasModel(data: outOfRange, file: "group.mdl") }
    }

    @Test("Only a sync type of 1 is random, as WinQuake tests it; the remaster's mg3 has models with others")
    func aliasSyncTypes() throws {
        // The header holds the signature, version, scale, origin, radius, eye position and six counts first.
        let offset = 72
        for (code, expected) in [(Int32(0), AliasModel.SyncType.synchronized), (1, .random), (.min, .synchronized)] {
            var data = Self.groupedAliasModel().data
            withUnsafeBytes(of: code.littleEndian) { data.replaceSubrange(offset..<offset + 4, with: $0) }
            #expect(try AliasModel(data: data, file: "sync.mdl").syncType == expected)
        }
    }

    @Test("Sprites decode frame groups")
    func spriteGroups() throws {
        var spr = ByteBuilder()
        spr.append(signature: "IDSP")
        spr.append(Int32(1))
        spr.append(Int32(4))
        spr.append(Float(1))
        for value: Int32 in [2, 1, 1] { spr.append(value) }
        spr.append(Float(0))
        spr.append(Int32(1))
        spr.append(Int32(1))
        spr.append(Int32(2))
        spr.append(Float(0.25))
        spr.append(Float(0.5))
        for firstPixel: UInt8 in [4, 7] {
            for value: Int32 in [-1, 1, 2, 1] { spr.append(value) }
            spr.append(bytes: [firstPixel, 255])
        }
        let sprite = try SpriteModel(data: spr.data, file: "group.spr")
        #expect(sprite.orientation == .viewParallelOriented)
        #expect(sprite.frames[0].elements[0].origin == SIMD2(-1, 1))
        #expect(sprite.frames[0].elements[1].image.pixels == [7, 255])
        expectMalformed(file: "group.spr") { try SpriteModel(data: spr.data.dropLast(), file: "group.spr") }
    }
}
