// SPDX-License-Identifier: GPL-2.0-or-later
import Testing

extension Tag {
    /// A tag for tests that need the retail `id1` pack files.
    ///
    /// Skipped when they cannot be found.
    @Tag public static var retailData: Tag
    /// Compares SwiftQuake against traces captured from the original C engine.
    @Tag public static var parity: Tag
}
