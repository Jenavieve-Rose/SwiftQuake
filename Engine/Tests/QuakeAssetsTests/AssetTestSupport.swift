// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeFoundation
import Testing

/// Expects a decode to fail with a diagnostic that names the file and, when given, the section and byte offset.
func expectMalformed<Value>(
    file: String,
    section: String? = nil,
    offset: Int? = nil,
    sourceLocation: SourceLocation = #_sourceLocation,
    _ decode: () throws -> Value
) {
    let error = #expect(throws: MalformedDataError.self, sourceLocation: sourceLocation) { _ = try decode() }
    guard let error else { return }
    #expect(error.file == file, sourceLocation: sourceLocation)
    if let section { #expect(error.section == section, sourceLocation: sourceLocation) }
    if let offset { #expect(error.offset == offset, sourceLocation: sourceLocation) }
    #expect(!error.reason.isEmpty, sourceLocation: sourceLocation)
}

extension Data {
    func int32(at offset: Int) -> Int {
        Int(Int32(littleEndian: withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Int32.self) }))
    }

    mutating func overwrite<Value: FixedWidthInteger>(_ value: Value, at offset: Int) {
        Swift.withUnsafeBytes(of: value.littleEndian) { replaceSubrange(offset..<offset + $0.count, with: $0) }
    }
}

/// A folder holding `id1` and some mods, removed when the test ends.
final class TemporaryInstall {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    deinit { try? FileManager.default.removeItem(at: root) }

    func write(_ text: String, to path: String) throws {
        try write(Data(text.utf8), to: path)
    }

    func write(_ data: Data, to path: String) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    func folder(_ name: String) throws {
        try FileManager.default.createDirectory(
            at: root.appending(path: name, directoryHint: .isDirectory), withIntermediateDirectories: true)
    }
}
