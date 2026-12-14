// SPDX-License-Identifier: GPL-2.0-or-later
import CryptoKit
import Foundation

/// Finds the retail Quake data used by tests tagged `.retailData`.
///
/// Set `SWIFTQUAKE_DATA` to an `id1` directory, or place the data in `Original Files/id1` or
/// `Game Files/id1` beside the project. Tests use `RetailData.isAvailable` with `.enabled(if:)` so they skip cleanly.
///
/// The enum has no instances. ``directory`` is found once, when first used: from the environment variable if
/// set, otherwise by walking up from this file's folder looking for either folder. The digest checks let a
/// test confirm it has the unmodified retail files before it asserts exact counts.
///
/// ```swift
/// @Suite("Retail game data", .tags(.retailData), .enabled(if: RetailData.isAvailable, "needs Game Files/id1"))
/// struct RetailAssetTests {
///     @Test func pakOpens() throws {
///         let pak = try #require(RetailData.file("pak0.pak"))
///         // …read the file…
///     }
/// }
/// ```
public enum RetailData {
    /// The name of the environment variable that holds the path of the `id1` directory.
    public static let environmentKey = "SWIFTQUAKE_DATA"

    /// The SHA-256 digests, as lowercase hexadecimal, of the registered 1.06 release's pack files, by
    /// lowercase file name.
    ///
    /// Shareware or modified packs are rejected so counts stay exact.
    public static let expectedDigests = [
        "pak0.pak": "35a9c55e5e5a284a159ad2a62e0e8def23d829561fe2f54eb402dbc0a9a946af",
        "pak1.pak": "94e355836ec42bc464e4cbe794cfb7b5163c6efa1bcc575622bb36475bf1cf30",
    ]

    /// The `id1` directory, or `nil` when no copy can be found.
    public static let directory: URL? = locateDirectory(
        environment: ProcessInfo.processInfo.environment,
        searchingUpwardFrom: URL(filePath: #filePath).deletingLastPathComponent()
    )

    /// A Boolean value that indicates whether the retail data was found.
    ///
    /// Pass it to `.enabled(if:)` so tests that need the data skip when it is missing.
    public static var isAvailable: Bool { directory != nil }

    /// Returns the location of a file inside the `id1` directory.
    ///
    /// The file isn't checked for existence.
    ///
    /// ```swift
    /// let url = try #require(RetailData.file("pak0.pak"))
    /// ```
    ///
    /// - Parameter name: The file's name or path relative to `id1`.
    /// - Returns: The file's URL, or `nil` when the data wasn't found.
    public static func file(_ name: String) -> URL? {
        directory?.appending(path: name)
    }

    /// The SHA-256 digests, as lowercase hexadecimal, of the mission packs' `pak0.pak` as released (the 2021
    /// re-release's copies), by game folder name (`hipnotic` and `rogue`), pinned like id1's.
    public static let missionPackDigests = [
        "hipnotic": "5963cc2ab77504de8f2d49df313791fc7155fb2c954589c271d4e172708c7363",
        "rogue": "19309481ebc14cd027cd747798e7d80931d6e02a84370fd2b042b20f9ec67da7",
    ]

    /// Returns `true` if the mission pack's folder sits beside `id1` with its released `pak0.pak`;
    /// otherwise, `false`.
    ///
    /// Also `false` when the retail data wasn't found or `game` isn't in ``missionPackDigests``.
    ///
    /// ```swift
    /// .enabled(if: RetailData.hasMissionPack("hipnotic"), "needs the Scourge of Armagon data")
    /// ```
    ///
    /// - Parameter game: The mission pack's folder name: `hipnotic` or `rogue`.
    /// - Returns: Whether the folder holds the released `pak0.pak`.
    public static func hasMissionPack(_ game: String) -> Bool {
        guard let directory, let expected = missionPackDigests[game] else { return false }
        let url = directory.deletingLastPathComponent().appending(path: "\(game)/pak0.pak")
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == expected
    }

    /// Returns each level's game, map and table from the campaign checkpoints, in the fixture's order.
    ///
    /// The checkpoints are pinned from the C reference with `Reference/verify_campaign.py --pin`.
    ///
    /// The fixture is `campaign-v1.tsv` in the `QuakeHostTests` folder. A line starting with `== ` names a
    /// level (game, then map), and the lines after it, except empty ones and those starting with `#`, are
    /// that level's table, each ending in a newline.
    ///
    /// - Returns: One entry for each level, with its game folder, map name and table text.
    /// - Throws: An error if the fixture can't be read.
    public static func campaignCheckpoints() throws -> [(game: String, map: String, table: String)] {
        let url = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../QuakeHostTests/Fixtures/campaign-v1.tsv").standardizedFileURL
        let text = try String(contentsOf: url, encoding: .isoLatin1)
        var levels: [(game: String, map: String, table: String)] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("== ") {
                let names = line.dropFirst(3).split(separator: " ")
                levels.append((String(names[0]), String(names[1]), ""))
            } else if !line.isEmpty, !line.hasPrefix("#"), !levels.isEmpty {
                levels[levels.count - 1].table += line + "\n"
            }
        }
        return levels
    }

    /// Returns `true` if a pack file in the located data matches the retail release byte for byte;
    /// otherwise, `false`.
    ///
    /// Also `false` when the data wasn't found or `name` isn't one of ``expectedDigests``.
    ///
    /// ```swift
    /// let isRetail = try RetailData.hasExpectedDigest("pak0.pak")
    /// ```
    ///
    /// - Parameter name: The pack file's name, such as `pak0.pak`.
    /// - Returns: Whether the file's SHA-256 digest matches.
    /// - Throws: An error if the file exists but can't be read.
    public static func hasExpectedDigest(_ name: String) throws -> Bool {
        guard let directory else { return false }
        return try hasExpectedDigest(name, in: directory)
    }

    /// Returns `true` if `name` inside `directory` matches the retail release byte for byte; otherwise,
    /// `false`.
    ///
    /// Names are compared case-insensitively, as retail installs often ship `PAK0.PAK`. The result is
    /// `false` when `name` isn't one of ``expectedDigests`` or the file doesn't exist.
    ///
    /// - Parameters:
    ///   - name: The pack file's name.
    ///   - directory: The folder that should hold it.
    /// - Returns: Whether the file's SHA-256 digest matches.
    /// - Throws: An error if the file exists but can't be read.
    public static func hasExpectedDigest(_ name: String, in directory: URL) throws -> Bool {
        guard let expected = expectedDigests[name.lowercased()] else { return false }
        let url = directory.appending(path: name)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let digest = SHA256.hash(data: try Data(contentsOf: url, options: .mappedIfSafe))
        return digest.map { String(format: "%02x", $0) }.joined() == expected
    }

    /// Returns the configured directory when `SWIFTQUAKE_DATA` is set; otherwise, the first `Original Files/id1`
    /// or `Game Files/id1` found walking up from `start`.
    ///
    /// The fixtures were recorded from the 1996 release. `Original Files` wins in each folder, so that
    /// `Game Files` can hold another version, such as the 2021 remaster, for play.
    ///
    /// A configured directory without `pak0.pak` yields `nil` rather than falling back, so a typo never tests
    /// other data.
    ///
    /// An empty variable counts as not set.
    ///
    /// - Parameters:
    ///   - environment: The process environment, searched for `SWIFTQUAKE_DATA`.
    ///   - start: The folder to start the upward search from.
    /// - Returns: The `id1` directory, or `nil` when none holds `pak0.pak`.
    public static func locateDirectory(environment: [String: String], searchingUpwardFrom start: URL) -> URL? {
        if let configured = environment[environmentKey], !configured.isEmpty {
            let url = URL(filePath: configured, directoryHint: .isDirectory)
            return containsPackFiles(url) ? url : nil
        }
        var folder = start
        while folder.pathComponents.count > 1 {
            for name in ["Original Files/id1", "Game Files/id1"] {
                let candidate = folder.appending(path: name, directoryHint: .isDirectory)
                if containsPackFiles(candidate) { return candidate }
            }
            folder.deleteLastPathComponent()
        }
        return nil
    }

    /// Returns `true` if `directory` holds a `pak0.pak`; otherwise, `false`.
    ///
    /// - Parameter directory: The folder to check.
    /// - Returns: Whether `pak0.pak` exists there.
    private static func containsPackFiles(_ directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appending(path: "pak0.pak").path)
    }
}
