// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeFoundation
import QuakeTestSupport
import Testing

@Suite("Game file system")
struct GameFileSystemTests {
    private static func pack(_ entries: [(path: String, text: String)]) -> Data {
        var body = ByteBuilder()
        var directory = ByteBuilder()
        for entry in entries {
            directory.append(entry.path, paddedTo: 56)
            directory.append(Int32(12 + body.count))
            directory.append(Int32(entry.text.utf8.count))
            body.append(bytes: entry.text.utf8)
        }
        var file = ByteBuilder()
        file.append(signature: "PACK")
        file.append(Int32(12 + body.count))
        file.append(Int32(directory.count))
        file.append(bytes: body.bytes)
        file.append(bytes: directory.bytes)
        return file.data
    }

    private final class GameFolder {
        let root = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        var id1: URL { root.appending(path: "ID1", directoryHint: .isDirectory) }

        init() throws {
            try FileManager.default.createDirectory(at: id1, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        func write(_ data: Data, to name: String) throws {
            try data.write(to: id1.appending(path: name))
        }
    }

    @Test("Later packs override earlier ones, packs override loose files, and numbering stops at a gap")
    func searchOrder() throws {
        let folder = try GameFolder()
        try folder.write(Self.pack([("config.cfg", "base"), ("same", "base")]), to: "PAK0.PAK")
        try folder.write(Self.pack([("config.cfg", "episode"), ("same", "first"), ("same", "second")]), to: "PAk1.pAk")
        try folder.write(Self.pack([("unused", "gap")]), to: "pak3.pak")
        for name in ["config.cfg", "loose"] { try folder.write(Data("loose".utf8), to: name) }

        let files = try GameFileSystem(directory: folder.root)
        #expect(files.packNames == ["PAk1.pAk", "PAK0.PAK"])
        #expect(try files.file("same").contents == Data("first".utf8), "The first duplicate in a pack wins")
        #expect(try files.file("config.cfg").source == "PAk1.pAk")
        #expect(try files.file("loose").contents == Data("loose".utf8))
        expectMalformed(file: "unused") { try files.file("unused") }
        expectMalformed(file: "../outside") { try files.file("../outside") }

        let scripts = PackedScripts(files: files)
        #expect(scripts.script(named: "config.cfg") == "episode")
    }

    @Test("Loose files in several formats: the game's folder in full before id1, then the order asked")
    func looseFilesInAnyFormat() throws {
        let folder = try GameFolder()
        let mod = folder.root.appending(path: "mod", directoryHint: .isDirectory)
        for directory in [folder.id1, mod] {
            try FileManager.default.createDirectory(
                at: directory.appending(path: "music"), withIntermediateDirectories: true)
        }
        try Data().write(to: folder.id1.appending(path: "music/track02.wav"))
        for name in ["track02.mp3", "track02.ogg"] { try Data().write(to: mod.appending(path: "music/" + name)) }

        let files = try GameFileSystem(directory: folder.root, game: "mod")
        let paths = ["wav", "ogg", "mp3", "flac"].map { "music/track02." + $0 } + ["../ID1/music/track02.wav"]
        let found = files.looseFileURLs(anyOf: paths).map { url in
            url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent + "/" + url.lastPathComponent
        }
        #expect(found == ["mod/track02.ogg", "mod/track02.mp3", "ID1/track02.wav"])
        #expect(try GameFileSystem(directory: folder.root).looseFileURLs(anyOf: paths).count == 1)
    }

    @Test("A pack entry that points past the end names the entry")
    func corruptPack() throws {
        let folder = try GameFolder()
        var broken = Self.pack([("file", "content")])
        broken.overwrite(Int32.max, at: broken.count - 4)
        try folder.write(broken, to: "PAK0.PAK")
        expectMalformed(file: "PAK0.PAK", section: "file") { try GameFileSystem(directory: folder.id1) }
    }

    @Test(
        "Retail packs are the registered 1.06 release",
        .tags(.retailData), .enabled(if: RetailData.isAvailable, "needs Game Files/id1"),
        arguments: ["pak0.pak", "pak1.pak"])
    func retailDigests(pack: String) throws {
        #expect(try RetailData.hasExpectedDigest(pack))
    }

    @Test(
        "Retail packs list every entry", .tags(.retailData),
        .enabled(if: RetailData.isAvailable, "needs Game Files/id1"))
    func retailEntryCounts() throws {
        let files = try GameFileSystem(directory: try #require(RetailData.directory))
        #expect(files.packNames.map { $0.lowercased() } == ["pak1.pak", "pak0.pak"])
        #expect(files.packs.map(\.paths.count) == [85, 339])
    }
}
