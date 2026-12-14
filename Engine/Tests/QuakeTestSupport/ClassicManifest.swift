// SPDX-License-Identifier: GPL-2.0-or-later
import CryptoKit
import Foundation

/// The frozen classic-profile oracle: `Reference/classic.manifest` lists the SHA-256 of every WinQuake patch,
/// harness file, `verify_*.py` and 1.x fixture. 2.0 may add files to the manifest but never change one it lists.
///
/// A test loads the manifest with ``load(root:)`` and asserts that ``mismatches(root:)`` is empty. The manifest's
/// text is the output of `shasum -a 256`, which ``init(text:)`` parses.
///
/// ```swift
/// let manifest = try ClassicManifest.load()
/// #expect(manifest.mismatches().isEmpty)
/// ```
public struct ClassicManifest: Sendable {
    /// One pinned file: its path from the repository root and its expected digest.
    ///
    /// ```swift
    /// let entry = ClassicManifest.Entry(path: "Reference/verify_assets.py", digest: digest)
    /// ```
    public struct Entry: Sendable, Equatable {
        /// The file's path from the repository root.
        public let path: String

        /// The file's expected SHA-256 digest, as 64 lowercase hexadecimal digits.
        public let digest: String

        /// Creates an entry for a pinned file.
        ///
        /// - Parameters:
        ///   - path: The file's path from the repository root.
        ///   - digest: The file's expected SHA-256 digest in hexadecimal.
        public init(path: String, digest: String) {
            self.path = path
            self.digest = digest
        }
    }

    /// A listed file that is missing or no longer matches its digest.
    ///
    /// ``mismatches(root:)`` returns one for each file that has drifted from the manifest; the ``description``
    /// reads well as a test failure message.
    public struct Mismatch: Sendable, Equatable, CustomStringConvertible {
        /// The file's path from the repository root.
        public let path: String

        /// The digest the manifest lists.
        public let expected: String

        /// The digest of the file as found, or `nil` when it is missing.
        public let actual: String?

        public var description: String {
            "\(path): expected \(expected), found \(actual ?? "no file")"
        }
    }

    /// The pinned files, in the manifest's order.
    public let entries: [Entry]

    /// The repository root, found from this source file's location.
    public static let repositoryRoot = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../..").standardizedFileURL

    /// Creates a manifest from entries already in hand.
    ///
    /// - Parameter entries: The pinned files.
    public init(entries: [Entry]) {
        self.entries = entries
    }

    /// Creates a manifest by parsing `shasum -a 256` output.
    ///
    /// Each line is `<64 hex digits>  <path>` with two spaces between; `#` comment lines and blank lines are
    /// skipped. Digests are lowercased.
    ///
    /// - Parameter text: The manifest's text.
    /// - Throws: ``ManifestError`` for the first line that isn't a comment, blank or `<digest>  <path>`.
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

    /// Returns the manifest read from `Reference/classic.manifest` under `root`.
    ///
    /// - Parameter root: The repository root; by default, the root found from this source file's location.
    /// - Returns: The parsed manifest.
    /// - Throws: The file error when the manifest can't be read, or ``ManifestError`` when a line is malformed.
    public static func load(root: URL = repositoryRoot) throws -> ClassicManifest {
        let text = try String(contentsOf: root.appending(path: "Reference/classic.manifest"), encoding: .utf8)
        return try ClassicManifest(text: text)
    }

    /// Returns every listed file under `root` that is missing or changed; empty when the classic oracle is
    /// intact.
    ///
    /// - Parameter root: The repository root; by default, the root found from this source file's location.
    /// - Returns: One ``Mismatch`` for each file that is missing or whose SHA-256 differs from the manifest.
    public func mismatches(root: URL = repositoryRoot) -> [Mismatch] {
        entries.compactMap { entry in
            let url = root.appending(path: entry.path)
            let actual = (try? Data(contentsOf: url, options: .mappedIfSafe)).map(Self.sha256)
            return actual == entry.digest ? nil : Mismatch(path: entry.path, expected: entry.digest, actual: actual)
        }
    }

    /// Returns the SHA-256 digest of `data` as lowercase hexadecimal.
    ///
    /// - Parameter data: The bytes to hash.
    /// - Returns: 64 lowercase hexadecimal digits.
    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// A manifest line that is not `<digest>  <path>`.
///
/// ``ClassicManifest/init(text:)`` throws one for the first bad line, so a test failure names the line to fix.
public struct ManifestError: Error, Sendable, Equatable {
    /// The line's number in the manifest, counting from 1.
    public let line: Int

    /// The text of the line.
    public let text: String

    /// Creates an error for a bad line.
    ///
    /// - Parameters:
    ///   - line: The line's number in the manifest, counting from 1.
    ///   - text: The text of the line.
    public init(line: Int, text: String) {
        self.line = line
        self.text = text
    }
}
