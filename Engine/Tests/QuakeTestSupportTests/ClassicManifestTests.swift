// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeTestSupport
import Testing

/// T11.1: the frozen classic manifest passes at the branch point and catches a one-byte change.
@Suite("Classic manifest")
struct ClassicManifestTests {
    @Test("Every file the manifest lists is unchanged since the v2 branch point")
    func repositoryMatchesManifest() throws {
        let manifest = try ClassicManifest.load()
        #expect(manifest.entries.count >= 53)
        #expect(manifest.entries.contains { $0.path == "Reference/capture.c" })
        #expect(manifest.entries.contains { $0.path == "Scripts/parity.sh" })
        #expect(manifest.mismatches().isEmpty, "\(manifest.mismatches())")
    }

    @Test("Changing one byte of a listed fixture is reported")
    func oneByteChangeFails() throws {
        let manifest = try ClassicManifest.load()
        let entry = try #require(manifest.entries.first { $0.path.hasSuffix("Fixtures/room.traces.tsv") })
        let scratch = FileManager.default.temporaryDirectory.appending(
            path: "ClassicManifestTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let copy = scratch.appending(path: entry.path)
        try FileManager.default.createDirectory(
            at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        var bytes = try Data(contentsOf: ClassicManifest.repositoryRoot.appending(path: entry.path))
        let single = ClassicManifest(entries: [entry])
        try bytes.write(to: copy)
        #expect(single.mismatches(root: scratch).isEmpty)

        bytes[bytes.startIndex] ^= 0x01
        try bytes.write(to: copy)
        let found = single.mismatches(root: scratch)
        #expect(found.map(\.path) == [entry.path])
        #expect(found.first?.actual != nil)
    }

    @Test("A removed file is reported as missing")
    func missingFileFails() {
        let entry = ClassicManifest.Entry(path: "Reference/no-such-file", digest: String(repeating: "0", count: 64))
        #expect(ClassicManifest(entries: [entry]).mismatches().first?.actual == nil)
    }

    @Test(
        "Malformed lines are rejected with their line number",
        arguments: [
            "abc  file", String(repeating: "g", count: 64) + "  file", String(repeating: "a", count: 64) + " x",
        ])
    func rejectsMalformedLines(line: String) {
        #expect(throws: ManifestError(line: 2, text: line)) {
            try ClassicManifest(text: "# comment\n\(line)\n")
        }
    }
}
