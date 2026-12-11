// SPDX-License-Identifier: GPL-2.0-or-later
// 2.0 chunk 12.3: limits that differ by profile. Classic keeps WinQuake's checks; extended accepts what vkQuake
// accepts (decisions D-30 and D-32) and still rejects what vkQuake rejects.
import Foundation
import QuakeAssets
import QuakeFoundation
import Testing

@Suite("BSP validation by profile")
struct BSPProfileValidationTests {
    private enum Layout {
        static let textureInfo = 6, faces = 7
        static let textureInfoSize = 40, faceSize = 20
    }

    private static func room() throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "room", withExtension: "bsp", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    private static func lumpStart(_ lump: Int, in bytes: Data) -> Int { bytes.int32(at: 4 + 8 * lump) }
    private static func recordCount(_ lump: Int, size: Int, in bytes: Data) -> Int {
        bytes.int32(at: 8 + 8 * lump) / size
    }

    /// The room with every texture axis scaled by `scale` and no lightmaps, so only the extent limit can fail.
    private static func stretched(by scale: Float) throws -> Data {
        var bytes = try room()
        let infos = lumpStart(Layout.textureInfo, in: bytes)
        for info in 0..<recordCount(Layout.textureInfo, size: Layout.textureInfoSize, in: bytes) {
            for component in [0, 1, 2, 4, 5, 6] {
                let offset = infos + info * Layout.textureInfoSize + component * 4
                let value = Float(bitPattern: UInt32(truncatingIfNeeded: bytes.int32(at: offset)))
                bytes.overwrite((value * scale).bitPattern, at: offset)
            }
        }
        let faces = lumpStart(Layout.faces, in: bytes)
        for face in 0..<recordCount(Layout.faces, size: Layout.faceSize, in: bytes) {
            bytes.overwrite(Int32(-1), at: faces + face * Layout.faceSize + 16)
        }
        return bytes
    }

    @Test("Surface extents: 256 in classic, 2,000 in extended")
    func surfaceExtents() throws {
        let wide = try Self.stretched(by: 4)
        expectMalformed(file: "room.bsp", section: "faces") { try BSPMap(data: wide, file: "room.bsp") }
        let map = try BSPMap(data: wide, file: "room.bsp", profile: .extended)
        let largest = map.surfaceExtents.map { max($0.size.x, $0.size.y) }.max() ?? 0
        #expect(largest > BSPMap.maximumSurfaceExtent && largest <= BSPMap.maximumExtendedSurfaceExtent)

        let tooWide = try Self.stretched(by: 10)
        expectMalformed(file: "room.bsp", section: "faces") {
            try BSPMap(data: tooWide, file: "room.bsp", profile: .extended)
        }
    }

    @Test("A light style past 63 is refused in classic and read as style 0 in extended")
    func lightStyles() throws {
        var bytes = try Self.room()
        let face = Self.lumpStart(Layout.faces, in: bytes)
        bytes[face + 12] = 70
        expectMalformed(file: "room.bsp", section: "faces", offset: face) { try BSPMap(data: bytes, file: "room.bsp") }
        let map = try BSPMap(data: bytes, file: "room.bsp", profile: .extended)
        #expect(map.faces[0].lightStyles[0] == 0)
    }

    @Test("A texture index past the texture list is refused in classic and left missing in extended")
    func missingTexture() throws {
        var bytes = try Self.room()
        let info = Self.lumpStart(Layout.textureInfo, in: bytes)
        bytes.overwrite(Int32(999), at: info + 32)
        expectMalformed(file: "room.bsp", section: "texinfo", offset: info) {
            try BSPMap(data: bytes, file: "room.bsp")
        }
        let map = try BSPMap(data: bytes, file: "room.bsp", profile: .extended)
        #expect(map.textureInfo[0].textureIndex == 999)
        #expect(!map.textures.indices.contains(999))
    }

    @Test("A face with two edges is refused in classic and kept in extended")
    func degenerateFace() throws {
        var bytes = try Self.room()
        let face = Self.lumpStart(Layout.faces, in: bytes)
        bytes.overwrite(Int16(2), at: face + 8)
        expectMalformed(file: "room.bsp", section: "faces", offset: face) { try BSPMap(data: bytes, file: "room.bsp") }
        let map = try BSPMap(data: bytes, file: "room.bsp", profile: .extended)
        #expect(map.faces[0].surfaceEdgeRange.count == 2)
    }
}
