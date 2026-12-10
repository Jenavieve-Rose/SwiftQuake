// SPDX-License-Identifier: GPL-2.0-or-later
import CryptoKit
import Foundation

/// The frozen classic-profile oracle: `Reference/classic.manifest` lists the SHA-256 of every WinQuake patch,
/// harness file, `verify_*.py` and 1.x fixture. 2.0 may add files to the manifest but never change one it lists.
public struct ClassicManifest: Sendable {
    /// One pinned file: its path from the repository root and its expected digest.
    public struct Entry: Sendable, Equatable {
        public let path: String
        public let digest: String

        public init(path: String, digest: String) {
            self.path = path
            self.digest = digest
        }
    }

    /// A listed file that is missing or no longer matches its digest.
    public struct Mismatch: Sendable, Equatable, CustomStringConvertible {
        public let path: String
        public let expected: String
        public let actual: String?

        public var description: String {
            "\(path): expected \(expected), found \(actual ?? "no file")"
        }
    }

    public let entries: [Entry]

    /// The repository root, found from this source file's location.
    public static let repositoryRoot = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../..").standardizedFileURL

    public init(entries: [Entry]) {
        self.entries = entries
    }

    /// Parses `shasum -a 256` output: `<64 hex digits>  <path>` per line, with `#` comments and blank lines.
    public init(text: String) throws(ManifestError) {
        var entries: [Entry] = []
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if line.isEmpty || line.hasPrefix("#") { continue }
            let digest = line.prefix(64)
            let separator = line.dropFirst(64).prefix(2)
            let path = String(line.dropFirst(66))
            guard digest.count == 64, digest.allSatisfy(\.isHexDigit), separator == "  ", !path.isEmpty else {
                throw ManifestError(line: index + 1, text: String(line))
            }
            entries.append(Entry(path: path, digest: digest.lowercased()))
        }
        self.entries = entries
    }

    /// Reads `Reference/classic.manifest` under `root`.
    public static func load(root: URL = repositoryRoot) throws -> ClassicManifest {
        let text = try String(contentsOf: root.appending(path: "Reference/classic.manifest"), encoding: .utf8)
        return try ClassicManifest(text: text)
    }

    /// Every listed file under `root` that is missing or changed; empty when the classic oracle is intact.
    public func mismatches(root: URL = repositoryRoot) -> [Mismatch] {
        entries.compactMap { entry in
            let url = root.appending(path: entry.path)
            let actual = (try? Data(contentsOf: url, options: .mappedIfSafe)).map(Self.sha256)
            return actual == entry.digest ? nil : Mismatch(path: entry.path, expected: entry.digest, actual: actual)
        }
    }

    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// A manifest line that is not `<digest>  <path>`.
public struct ManifestError: Error, Sendable, Equatable {
    public let line: Int
    public let text: String

    public init(line: Int, text: String) {
        self.line = line
        self.text = text
    }
}
