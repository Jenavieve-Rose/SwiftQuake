// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import Testing

@Suite("Game folder copy")
struct GameFolderCopyTests {
    /// A Quake folder and an empty library, removed when the test ends.
    private final class Folders {
        let root = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        var quake: URL { root.appending(path: "Quake", directoryHint: .isDirectory) }
        var library: URL { root.appending(path: "Library/SwiftQuake", directoryHint: .isDirectory) }

        deinit { try? FileManager.default.removeItem(at: root) }

        /// An empty pack: the signature, a directory offset of 12 and no entries.
        static let pack = "PACK\u{0C}\0\0\0\0\0\0\0"

        func write(_ text: String, to path: String, in base: URL? = nil) throws {
            let file = (base ?? quake).appending(path: path)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }

        func read(_ path: String) -> String? {
            (try? Data(contentsOf: library.appending(path: path))).map { String(decoding: $0, as: UTF8.self) }
        }
    }

    @Test("Every game folder is copied whole, under its name in lower case; hidden and loose top files stay")
    func copiesEverything() throws {
        let folders = Folders()
        try folders.write(Folders.pack, to: "ID1/PAK0.PAK")
        try folders.write("song", to: "ID1/music/track02.m4a")
        try folders.write("map", to: "Copper/maps/start.bsp")
        try folders.write("progs", to: "Copper/progs.dat")
        try folders.write("finder", to: "ID1/.DS_Store")
        try folders.write("dos", to: "quake.exe")

        let copy = try GameFolderCopy(from: folders.quake, into: folders.library)
        #expect(copy.items.count == 4)
        #expect(copy.totalBytes == 12 + 4 + 3 + 5)
        var reported: [Int64] = []
        try copy.perform { reported.append($0) }
        #expect(reported.last == copy.totalBytes)

        #expect(folders.read("id1/PAK0.PAK") == Folders.pack)
        #expect(folders.read("id1/music/track02.m4a") == "song")
        #expect(folders.read("copper/maps/start.bsp") == "map")
        #expect(folders.read("copper/progs.dat") == "progs")
        #expect(folders.read("id1/.DS_Store") == nil)
        #expect(folders.read("quake.exe") == nil)
        // The copy is a game folder of its own.
        #expect(try GameFileSystem(directory: folders.library).packNames == ["PAK0.PAK"])
    }

    @Test("Files the library has are kept, so its settings and saves survive the next copy")
    func keepsLibraryFiles() throws {
        let folders = Folders()
        try folders.write(Folders.pack, to: "id1/pak0.pak")
        try folders.write("from the game", to: "id1/config.cfg")
        try folders.write("from SwiftQuake", to: "id1/config.cfg", in: folders.library)

        try GameFolderCopy(from: folders.quake.appending(path: "id1"), into: folders.library).perform()
        #expect(folders.read("id1/config.cfg") == "from SwiftQuake")
        #expect(folders.read("id1/pak0.pak") == Folders.pack)
        #expect(try GameFolderCopy(from: folders.quake, into: folders.library).items.isEmpty)
    }

    @Test("A game whose packs are another version of the library's is left alone, not mixed with it")
    func differentVersionIsNotMixed() throws {
        let folders = Folders()
        // The remaster's one large pack, where the library has the original's two.
        try folders.write(Folders.pack + "remaster", to: "id1/pak0.pak")
        try folders.write("remaster song", to: "id1/music/track03.ogg")
        try folders.write(Folders.pack, to: "dopa/pak0.pak")
        try folders.write(Folders.pack, to: "id1/PAK0.PAK", in: folders.library)
        try folders.write(Folders.pack, to: "id1/PAK1.PAK", in: folders.library)

        let copy = try GameFolderCopy(from: folders.quake, into: folders.library)
        #expect(copy.conflictingGames == ["id1"])
        #expect(copy.items.map(\.source.lastPathComponent) == ["pak0.pak"])
        try copy.perform()
        #expect(folders.read("id1/PAK0.PAK") == Folders.pack)
        #expect(folders.read("id1/music/track03.ogg") == nil)
        #expect(folders.read("dopa/pak0.pak") == Folders.pack)
    }

    @Test("Choosing the library itself copies nothing")
    func libraryIsItsOwnSource() throws {
        let folders = Folders()
        try folders.write(Folders.pack, to: "id1/pak0.pak", in: folders.library)
        #expect(try GameFolderCopy(from: folders.library, into: folders.library).items.isEmpty)
    }
}
