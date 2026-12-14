// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeTestSupport
import Testing

@testable import SwiftQuake

@Suite("Game data library")
@MainActor
struct GameDataLibraryTests {
    @Test("Starts with no folder chosen when the environment names none")
    func startsUnchosen() {
        #expect(GameDataLibrary(environment: [:]).status == .notChosen)
        #expect(GameDataLibrary(environment: ["SWIFTQUAKE_DATA": ""]).status == .notChosen)
    }

    @Test("A folder without pack files is reported as unusable")
    func rejectsEmptyFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let library = GameDataLibrary()
        library.choose(folder)
        guard case .unusable(let reported, _) = library.status else {
            Issue.record("Expected .unusable, got \(library.status)")
            return
        }
        #expect(reported == folder)
    }

    @Test("The retail folder mounts both packs", .tags(.retailData), .enabled(if: RetailData.isAvailable))
    func mountsRetailData() throws {
        let folder = try #require(RetailData.directory)
        let library = GameDataLibrary(environment: ["SWIFTQUAKE_DATA": folder.path])
        guard case .found(_, let packNames) = library.status else {
            Issue.record("Expected .found, got \(library.status)")
            return
        }
        #expect(packNames.count == 2)
    }

    /// A Quake folder holding id1 with an empty pack, and a library folder, removed when the test ends.
    private final class Folders {
        let root = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        var quake: URL { root.appending(path: "Quake", directoryHint: .isDirectory) }
        var library: URL { root.appending(path: "SwiftQuake", directoryHint: .isDirectory) }

        init() throws {
            // An empty pack: the signature, a directory offset of 12 and no entries.
            try write(Data("PACK".utf8) + Data([12, 0, 0, 0, 0, 0, 0, 0]), to: "id1/pak0.pak")
            try write(Data("song".utf8), to: "id1/music/track02.m4a")
            try write(Data("progs".utf8), to: "copper/progs.dat")
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        func write(_ data: Data, to path: String) throws {
            let file = quake.appending(path: path)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
    }

    private static func waitForCopy(_ library: GameDataLibrary) async {
        for _ in 0..<500 {
            if case .copying = library.copyState { try? await Task.sleep(for: .milliseconds(10)) } else { return }
        }
    }

    @Test("The chosen folder is copied whole into the library, and the game then plays from the library")
    func copiesIntoLibrary() async throws {
        let folders = try Folders()
        let library = GameDataLibrary(libraryFolder: folders.library)
        library.choose(folders.quake)
        #expect(library.playFolder == library.folder)
        library.copyIntoLibrary()
        await Self.waitForCopy(library)
        #expect(library.copyState == .done)
        #expect(library.playFolder == folders.library)
        for path in ["id1/pak0.pak", "id1/music/track02.m4a", "copper/progs.dat"] {
            #expect(FileManager.default.fileExists(atPath: folders.library.appending(path: path).path))
        }
    }

    @Test("Another version of a game the library already has plays from the chosen folder")
    func playsTheChosenVersion() async throws {
        let folders = try Folders()
        let original = GameDataLibrary(libraryFolder: folders.library)
        original.choose(folders.quake)
        original.copyIntoLibrary()
        await Self.waitForCopy(original)

        // The player now has the remaster, whose pak0.pak has the same name and another size.
        try folders.write(
            Data("PACK".utf8) + Data([12, 0, 0, 0, 0, 0, 0, 0]) + Data("remaster".utf8), to: "id1/pak0.pak")
        let remaster = GameDataLibrary(libraryFolder: folders.library)
        remaster.choose(folders.quake)
        remaster.copyIntoLibrary()
        await Self.waitForCopy(remaster)
        #expect(remaster.copyState == .done)
        #expect(remaster.playFolder == remaster.folder)
    }

    @Test("When the chosen folder is gone, the library's copy is used")
    func usesLibraryWhenFolderIsGone() async throws {
        let folders = try Folders()
        let first = GameDataLibrary(libraryFolder: folders.library)
        first.choose(folders.quake)
        first.copyIntoLibrary()
        await Self.waitForCopy(first)
        try FileManager.default.removeItem(at: folders.quake)

        let library = GameDataLibrary(remembered: folders.quake, libraryFolder: folders.library)
        #expect(library.games == ["id1"])
        library.copyIntoLibrary()
        await Self.waitForCopy(library)
        #expect(library.playFolder?.standardizedFileURL.path.hasSuffix("SwiftQuake") == true)
    }
}
