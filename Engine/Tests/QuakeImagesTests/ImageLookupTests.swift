// SPDX-License-Identifier: GPL-2.0-or-later
// 2.0 chunk 12.5: `Image_LoadImage`'s search order and vkQuake's external texture paths.
import Foundation
import QuakeAssets
import Testing

@testable import QuakeImages

@Suite("Image lookup")
struct ImageLookupTests {
    /// A folder holding `id1` and `mod`, removed when the test ends.
    private final class Install {
        let root = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)

        deinit { try? FileManager.default.removeItem(at: root) }

        init() throws {
            for folder in ["id1", "mod"] {
                try FileManager.default.createDirectory(
                    at: root.appending(path: folder, directoryHint: .isDirectory), withIntermediateDirectories: true)
            }
        }

        /// A 1 × 1 LMP of palette index `index`, or the same pixel as a grey TGA, at `path`.
        func write(_ path: String, index: UInt8) throws {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let bytes: [UInt8] =
                path.hasSuffix(".lmp")
                ? [1, 0, 0, 0, 1, 0, 0, 0, index]
                : [0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 1, 0, 8, 0x20, index]
            try Data(bytes).write(to: url)
        }

        var files: GameFileSystem { get throws { try GameFileSystem(directory: root, game: "mod") } }
    }

    @Test("In one folder the earlier extension wins; a higher folder beats a better extension")
    func order() throws {
        let install = try Install()
        try install.write("id1/gfx/a.tga", index: 1)
        try install.write("id1/gfx/a.lmp", index: 2)
        #expect(try install.files.image(named: "gfx/a")?.format == .rgba)
        try install.write("mod/gfx/a.lmp", index: 3)
        #expect(try install.files.image(named: "gfx/a")?.pixels == [3])
        #expect(try install.files.image(named: "gfx/none") == nil)
    }

    @Test("A minimum priority refuses an image found only in a lower folder")
    func minimumPriority() throws {
        let install = try Install()
        try install.write("id1/gfx/a.lmp", index: 1)
        #expect(try install.files.image(named: "gfx/a", minimumPriority: 1) == nil)
        try install.write("mod/gfx/a.lmp", index: 2)
        #expect(try install.files.image(named: "gfx/a", minimumPriority: 1)?.pixels == [2])
    }

    @Test("A texture is looked for under the map's name first; a warp texture's mark is written #")
    func externalTexture() throws {
        let install = try Install()
        try install.write("mod/maps/e1m1.bsp", index: 0)
        try install.write("id1/textures/#water.tga", index: 5)
        let files = try install.files
        let map = try files.file("maps/e1m1.bsp")
        #expect(try files.externalTexture(named: "*water", forMap: map, isLevel: true)?.pixels[0] == 5)
        try install.write("id1/textures/e1m1/#water.tga", index: 6)
        #expect(try files.externalTexture(named: "*water", forMap: map, isLevel: true)?.pixels[0] == 6)
        // A brush model other than the level takes textures only from its own folder or above.
        #expect(try files.externalTexture(named: "*water", forMap: map, isLevel: false) == nil)
        try install.write("id1/textures/sky1.tga", index: 7)
        #expect(try files.externalTexture(named: "sky1", forMap: map, isLevel: true) == nil)
    }

    @Test("COM_StripExtension drops only an extension after the last slash")
    func stripping() {
        #expect(GameFileSystem.strippingExtension("b_bh10.bsp") == "b_bh10")
        #expect(GameFileSystem.strippingExtension("start/x.y/z") == "start/x.y/z")
        #expect(GameFileSystem.strippingExtension("plain") == "plain")
    }
}
