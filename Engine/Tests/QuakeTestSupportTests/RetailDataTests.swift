// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeTestSupport
import Testing

@Suite("Retail data discovery")
struct RetailDataTests {
    /// A temporary folder removed when the test ends.
    private final class ScratchFolder {
        let url = FileManager.default.temporaryDirectory.appending(
            path: "RetailDataTests-\(UUID().uuidString)", directoryHint: .isDirectory)

        init() throws {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: url) }
    }

    @Test(
        "The configured or project data is found, and its packs are the retail release",
        .tags(.retailData), .enabled(if: RetailData.isAvailable))
    func findsRetailData() throws {
        let directory = try #require(RetailData.directory)
        #expect(FileManager.default.fileExists(atPath: directory.appending(path: "pak0.pak").path))
        #expect(try RetailData.hasExpectedDigest("pak0.pak"))
        #expect(try RetailData.hasExpectedDigest("pak1.pak"))
    }

    @Test("A pack with the right name but different bytes is rejected", arguments: ["pak0.pak", "PAK1.PAK"])
    func rejectsWrongDigest(name: String) throws {
        let folder = try ScratchFolder()
        try Data("PACK not the retail release".utf8).write(to: folder.url.appending(path: name))
        #expect(try RetailData.hasExpectedDigest(name, in: folder.url) == false)
    }

    @Test("Missing and unknown pack files are never reported as retail")
    func rejectsMissingAndUnknownFiles() throws {
        let folder = try ScratchFolder()
        #expect(try RetailData.hasExpectedDigest("pak0.pak", in: folder.url) == false)
        try Data().write(to: folder.url.appending(path: "pak2.pak"))
        #expect(try RetailData.hasExpectedDigest("pak2.pak", in: folder.url) == false)
    }

    @Test("SWIFTQUAKE_DATA wins over the project search, and a wrong value finds nothing")
    func environmentOverridesSearch() throws {
        let configured = try ScratchFolder()
        try Data().write(to: configured.url.appending(path: "pak0.pak"))
        let found = RetailData.locateDirectory(
            environment: [RetailData.environmentKey: configured.url.path],
            searchingUpwardFrom: URL(filePath: "/"))
        #expect(found?.standardizedFileURL == configured.url.standardizedFileURL)

        let empty = try ScratchFolder()
        let missing = RetailData.locateDirectory(
            environment: [RetailData.environmentKey: empty.url.path],
            searchingUpwardFrom: URL(filePath: #filePath))
        #expect(missing == nil)
    }

    @Test("Without SWIFTQUAKE_DATA, Game Files/id1 is found in an enclosing folder")
    func searchesUpward() throws {
        let root = try ScratchFolder()
        let id1 = root.url.appending(path: "Game Files/id1", directoryHint: .isDirectory)
        let nested = root.url.appending(path: "SwiftQuake/Engine/Tests", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: id1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data().write(to: id1.appending(path: "pak0.pak"))

        let found = RetailData.locateDirectory(environment: [:], searchingUpwardFrom: nested)
        #expect(found?.standardizedFileURL.path == id1.standardizedFileURL.path)

        // The original release wins over whatever version is kept for play.
        let original = root.url.appending(path: "Original Files/id1", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: true)
        try Data().write(to: original.appending(path: "pak0.pak"))
        let preferred = RetailData.locateDirectory(environment: [:], searchingUpwardFrom: nested)
        #expect(preferred?.standardizedFileURL.path == original.standardizedFileURL.path)
    }
}
