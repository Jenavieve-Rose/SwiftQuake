// SPDX-License-Identifier: GPL-2.0-or-later
// 2.0 chunk 12.5: the texture WADs a level names, read as vkQuake 1.37 reads them (`W_LoadWadList`, `W_AddWadFile`,
// `Mod_LoadWadTexture`). T12.5 checks generated levels against vkQuake itself; these tests pin the rules.
import Foundation
import QuakeFoundation
import Testing

@testable import QuakeAssets

@Suite("External WADs")
struct ExternalWADTests {
    /// A 16 × 16 mip texture lump: a header, 340 bytes of mips and, when given, a colour count and colours.
    private static func miptex(_ name: String, seed: UInt8, width: Int32 = 16, palette: [UInt8]? = nil) -> Data {
        var data = Data(name.utf8.prefix(16)) + Data(count: 16 - min(name.utf8.count, 16))
        for value: Int32 in [width, 16, 40, 296, 360, 376] { data.overwriteAppending(value) }
        data += Data((0..<340).map { seed &+ UInt8(truncatingIfNeeded: $0) })
        if let palette {
            data.overwriteAppending(UInt16(palette.count / 3))
            data += Data(palette)
        }
        return data
    }

    /// A WAD of `(name, type, data)` lumps.
    private static func wad(_ signature: String, _ lumps: [(String, UInt8, Data)]) -> Data {
        var data = Data(signature.utf8) + Data(count: 8)
        var directory = Data()
        for (name, type, contents) in lumps {
            directory.overwriteAppending(Int32(data.count))
            directory.overwriteAppending(Int32(contents.count))
            directory.overwriteAppending(Int32(contents.count))
            directory += Data([type, 0, 0, 0]) + Data(name.utf8) + Data(count: 16 - name.utf8.count)
            data += contents
        }
        data.overwrite(Int32(lumps.count), at: 4)
        data.overwrite(Int32(data.count), at: 8)
        return data + directory
    }

    @Test(
        "A wad key's entries become base names with .wad; an empty entry is ?model?, a trailing ; adds nothing",
        arguments: [
            ("C:/dev/wads/first.wad;second;gfx\\third.wad", ["first.wad", "second.wad", "third.wad"]),
            ("hl;;never", ["hl.wad", "?model?.wad", "never.wad"]),
            ("ab;", ["ab.wad"]), ("a", ["?model?.wad"]), ("", []), ("x.y.wad", ["x.y.wad"]),
            ("../menu/m", ["?model?.wad"]),
        ])
    func fileNames(value: String, names: [String]) {
        #expect(ExternalWAD.fileNames(inWadKey: value) == names)
    }

    @Test("Only WAD2 and WAD3 files with lumps are read; a lump past the end is cut")
    func header() throws {
        #expect(ExternalWAD(path: "x.wad", data: Data("PACK".utf8) + Data(count: 8)) == nil)
        #expect(ExternalWAD(path: "x.wad", data: Self.wad("WAD2", [])) == nil)
        var data = Self.wad("WAD2", [("floor", 68, Self.miptex("floor", seed: 1))])
        data.overwrite(Int32(5000), at: data.count - 32 + 8)  // size well past the end, disk size still in range
        let wad = try #require(ExternalWAD(path: "x.wad", data: data))
        #expect(wad.lumps[0].size == 380)
        #expect(wad.lump(named: "FLOOR")?.name == "floor")
    }

    @Test("The first WAD holding the name decides; it must be a mip texture of non-zero size")
    func lookup() throws {
        let first = try #require(
            ExternalWAD(
                path: "a.wad", data: Self.wad("WAD2", [("wall", 66, Self.miptex("wall", seed: 1))])))
        let second = try #require(
            ExternalWAD(
                path: "b.wad",
                data: Self.wad(
                    "WAD2",
                    [("wall", 68, Self.miptex("wall", seed: 2)), ("roof", 68, Self.miptex("roof", seed: 3, width: 0))])
            ))
        #expect(try BSPMap.wadTexture(named: "wall", in: [first, second]) == nil)
        #expect(try BSPMap.wadTexture(named: "wall", in: [second, first])?.mipLevels[0].first == 2)
        #expect(try BSPMap.wadTexture(named: "roof", in: [second]) == nil)
        #expect(try BSPMap.wadTexture(named: "none", in: [second]) == nil)
    }

    @Test("A WAD3 texture of type 67 carries its palette; type 68 or a WAD2 does not")
    func palette() throws {
        let colours: [UInt8] = [1, 2, 3, 4, 5, 6]
        let halfLife = try #require(
            ExternalWAD(
                path: "hl.wad",
                data: Self.wad(
                    "WAD3",
                    [
                        ("step", 67, Self.miptex("step", seed: 4, palette: colours)),
                        ("floor", 68, Self.miptex("floor", seed: 5)),
                    ])))
        let step = try #require(try BSPMap.wadTexture(named: "step", in: [halfLife]))
        #expect(step.palette == colours)
        #expect(step.mipLevels[0] == (0..<256).map { 4 &+ UInt8($0) })
        #expect(try BSPMap.wadTexture(named: "floor", in: [halfLife])?.palette == nil)
        let quake = try #require(
            ExternalWAD(
                path: "q.wad", data: Self.wad("WAD2", [("step", 67, Self.miptex("step", seed: 4, palette: colours))])))
        #expect(try BSPMap.wadTexture(named: "step", in: [quake]) == nil)
    }
}
