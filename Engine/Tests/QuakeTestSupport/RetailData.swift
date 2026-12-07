// SPDX-License-Identifier: GPL-2.0-or-later
import CryptoKit
import Foundation

/// Finds the retail Quake data used by tests tagged `.retailData`.
///
/// Set `SWIFTQUAKE_DATA` to an `id1` directory, or place the data in `Game Files/id1` beside
/// the project. Tests use `RetailData.isAvailable` with `.enabled(if:)` so they skip cleanly.
public enum RetailData {
    public static let environmentKey = "SWIFTQUAKE_DATA"

    /// The registered 1.06 release. Shareware or modified packs are rejected so counts stay exact.
    public static let expectedDigests = [
        "pak0.pak": "35a9c55e5e5a284a159ad2a62e0e8def23d829561fe2f54eb402dbc0a9a946af",
        "pak1.pak": "94e355836ec42bc464e4cbe794cfb7b5163c6efa1bcc575622bb36475bf1cf30",
    ]

    /// The `id1` directory, or `nil` when no copy can be found.
    public static let directory: URL? = locateDirectory(
        environment: ProcessInfo.processInfo.environment,
        searchingUpwardFrom: URL(filePath: #filePath).deletingLastPathComponent()
    )

    public static var isAvailable: Bool { directory != nil }

    public static func file(_ name: String) -> URL? {
        directory?.appending(path: name)
    }

    /// Whether a pack file in the located data matches the retail release byte for byte.
    public static func hasExpectedDigest(_ name: String) throws -> Bool {
        guard let directory else { return false }
        return try hasExpectedDigest(name, in: directory)
    }

    /// Whether `name` inside `directory` matches the retail release byte for byte.
    /// Names are compared case-insensitively, as retail installs often ship `PAK0.PAK`.
    public static func hasExpectedDigest(_ name: String, in directory: URL) throws -> Bool {
        guard let expected = expectedDigests[name.lowercased()] else { return false }
        let url = directory.appending(path: name)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let digest = SHA256.hash(data: try Data(contentsOf: url, options: .mappedIfSafe))
        return digest.map { String(format: "%02x", $0) }.joined() == expected
    }

    /// The configured directory when `SWIFTQUAKE_DATA` is set, otherwise the first
    /// `Game Files/id1` found walking up from `start`. A configured directory without
    /// `pak0.pak` yields `nil` rather than falling back, so a typo never tests other data.
    public static func locateDirectory(environment: [String: String], searchingUpwardFrom start: URL) -> URL? {
        if let configured = environment[environmentKey], !configured.isEmpty {
            let url = URL(filePath: configured, directoryHint: .isDirectory)
            return containsPackFiles(url) ? url : nil
        }
        var folder = start
        while folder.pathComponents.count > 1 {
            let candidate = folder.appending(path: "Game Files/id1", directoryHint: .isDirectory)
            if containsPackFiles(candidate) { return candidate }
            folder.deleteLastPathComponent()
        }
        return nil
    }

    private static func containsPackFiles(_ directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appending(path: "pak0.pak").path)
    }
}
