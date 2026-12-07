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
}
