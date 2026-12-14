// SPDX-License-Identifier: GPL-2.0-or-later
import CryptoKit
import Foundation
import Testing

/// Finds the community mods the 2.0 parity suites use (2.0 chunk 11.9): `dopa`, `immortal`, `ad` and `copper`,
/// each in its folder beside `id1`.
///
/// Every file the suites read is pinned by SHA-256, so a mod's tests run only against the release they were written
/// for. A test that needs a mod uses `.enabled(if: ModData.isAvailable(.ad), ModData.skipReason(.ad))` and the
/// `.modData` tag; when the mod is absent or a different release, the test is skipped and says why.
public enum ModData {
    /// A community mod the parity suites use; its raw value is the name of its folder beside `id1`.
    ///
    /// ```swift
    /// let folder = ModData.directory(.ad)
    /// ```
    public enum Mod: String, CaseIterable, Sendable {
        /// Dimension of the Past (MachineGames, 2016), as shipped in the 2021 re-release.
        case dopa
        /// The Immortal Lock (2024), with the Quoth mod it runs on.
        case immortal
        /// Arcane Dimensions 1.80.
        case ad
        /// Copper 1.30.
        case copper
    }

    /// The pinned files of each release, by path inside the mod's folder.
    public static let expectedDigests: [Mod: [String: String]] = [
        .dopa: [
            "pak0.pak": "18a293f6e61ebb47d16acbba2d435141173b87e3985f137ddb846c4657c78610"
        ],
        .immortal: [
            "pak0.pak": "0ad2132bced06216d27060ae5bcb39747b47dbc90ccd2b2cc0c1a55807551693",
            "pak1.pak": "7f71aba85e7d160bbff4e195f9a992d52cc99ec685954418f55b920319b60b9b",
            "pak2.pak": "84dbc0e70d6140017eae03349595f04569a54569655b4cde92aeb069bc46f091",
            "maps/immortal.bsp": "27faa53786792ad63aa379c6f2eecd704853fd6df557926b5f59839698aca831",
            "maps/start.bsp": "ae56fe50378d9d3d5e9f76fd4bf1b048c06c31ae3ba741e586108c5c43cd46ff",
            "maps/spinny.bsp": "04d1ef1818217a47f648b6c0fb8e124e0eb4e79d8b9018ad86d903114c417269",
        ],
        .ad: [
            "pak0.pak": "117caa759bf9f161599ff693f561c68954519eda9cefb719a97cd5c1cd863ef3",
            "pak1.pak": "243e360503d33e7023aec21c73fb3f62399c9b39b78b31a9d2b5715009f22961",
            "pak2.pak": "4c82e0347952b38b0265fd34e0c3c3a6b6b4bea17642d18bf4189a97d93dd0f1",
        ],
        .copper: [
            "pak0.pak": "14a746abb95d03032dcf07202d9470cbc450c69a2a713d3a80bcdaeabe4262af",
            "progs.dat": "56055d61bac438c227f88b89a03e81401fdd52b10f6d3def0a3d9d261d223e9c",
            "csprogs.dat": "ab01bd807131a56a23b7ddf6153caa6f14979591193147fe6a14b5dd5086cab7",
        ],
    ]

    /// Returns the mod's folder beside the located `id1`, whether or not it is present.
    ///
    /// - Parameter mod: The mod to find.
    /// - Returns: The folder's URL, or `nil` when no retail `id1` was found.
    public static func directory(_ mod: Mod) -> URL? {
        RetailData.directory?.deletingLastPathComponent().appending(path: mod.rawValue, directoryHint: .isDirectory)
    }

    /// Returns why the mod's tests can't run, or `nil` when every pinned file is present and matches.
    ///
    /// - Parameter mod: The mod to check.
    /// - Returns: A sentence naming the missing or mismatched file, or `nil` when the mod is usable.
    public static func problem(_ mod: Mod) -> String? {
        guard let folder = directory(mod) else { return "no retail id1 found, so no \(mod.rawValue) beside it" }
        for (path, expected) in (expectedDigests[mod] ?? [:]).sorted(by: { $0.key < $1.key }) {
            let url = folder.appending(path: path)
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                return "\(mod.rawValue)/\(path) is missing"
            }
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            if digest != expected { return "\(mod.rawValue)/\(path) is not the pinned release" }
        }
        return nil
    }

    /// Returns `true` if every pinned file of the mod is present and matches its digest; otherwise, `false`.
    ///
    /// - Parameter mod: The mod to check.
    /// - Returns: Whether the mod's tests can run.
    public static func isAvailable(_ mod: Mod) -> Bool { problem(mod) == nil }

    /// Returns the comment a skipped test shows.
    ///
    /// - Parameter mod: The mod the test needs.
    /// - Returns: A comment saying the mod is needed beside `id1`, and why it isn't usable.
    public static func skipReason(_ mod: Mod) -> Comment {
        Comment(rawValue: "needs \(mod.rawValue) beside id1: " + (problem(mod) ?? "present"))
    }
}
