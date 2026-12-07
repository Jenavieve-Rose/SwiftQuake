// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeTestSupport
import Testing

@Suite("Retail game data", .tags(.retailData), .enabled(if: RetailData.isAvailable, "needs Game Files/id1"))
struct RetailAssetTests {
    private let assets: GameAssets

    init() throws {
        assets = try GameAssets(directory: try #require(RetailData.directory))
    }

    private func paths(withExtension fileExtension: String) -> [String] {
        assets.files.packedPaths.filter { $0.hasSuffix(".\(fileExtension)") }
    }

    @Test("Every level decodes")
    func levels() throws {
        let levels = paths(withExtension: "bsp")
        #expect(levels.count == 51)
        for path in levels {
            let file = try assets.files.file(path)
            _ = try BSPMap(data: file.contents, file: path, source: file.source)
        }
    }

    @Test("Every alias model and sprite decodes")
    func models() throws {
        let aliasModels = paths(withExtension: "mdl")
        let sprites = paths(withExtension: "spr")
        #expect(aliasModels.count == 79)
        #expect(sprites.count == 3)
        for path in aliasModels { _ = try assets.aliasModel(at: path) }
        for path in sprites { _ = try assets.spriteModel(at: path) }
    }

    @Test("Every sound decodes")
    func sounds() throws {
        let sounds = paths(withExtension: "wav")
        #expect(sounds.count == 225)
        for path in sounds {
            let sound = try assets.sound(at: path)
            #expect(sound.sampleRate == 11025 || sound.sampleRate == 22050, "\(path)")
        }
    }

    @Test("Every picture decodes")
    func pictures() throws {
        // Tables, not pictures: the palette, the colormap, the video mode list and the registered-version check.
        let nonPictures = ["gfx/palette.lmp", "gfx/colormap.lmp", "gfx/vidmodes.lmp", "gfx/pop.lmp"]
        let lumpPictures = paths(withExtension: "lmp").filter { !nonPictures.contains($0) }
        #expect(lumpPictures.count == 53)
        for path in lumpPictures { _ = try assets.picture(at: path) }

        let wad = try assets.wad()
        let wadPictures = wad.lumps.filter { $0.kind == .statusBarPicture }
        #expect(wadPictures.count == 162)
        for lump in wadPictures { _ = try wad.picture(named: lump.name) }
    }
}
