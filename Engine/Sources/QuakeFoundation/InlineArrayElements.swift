// SPDX-License-Identifier: GPL-2.0-or-later

// Fixed-size disk fields (light styles, ambient levels, hull roots, mip levels, palettes) are `InlineArray`s.
// The standard library gives them neither `Equatable` nor a `Sequence` before macOS 27, so these fill the gap.
extension InlineArray {
    /// The elements in order, as an `Array`.
    public var elements: [Element] { indices.map { self[$0] } }

    /// Returns `true` if every element satisfies a predicate; otherwise, `false`.
    ///
    /// The elements are checked in index order, up to the first that fails. An empty array returns `true`.
    ///
    /// ```swift
    /// let allDark = styles.allSatisfy { $0 == 0 }
    /// ```
    ///
    /// - Parameter predicate: Called with each element in turn; it may throw.
    /// - Returns: `true` if `predicate` returned `true` for every element; otherwise, `false`.
    /// - Throws: Whatever error `predicate` throws.
    public func allSatisfy<E: Error>(_ predicate: (Element) throws(E) -> Bool) throws(E) -> Bool {
        for index in indices where try !predicate(self[index]) { return false }
        return true
    }

    /// Returns the index of the first element that satisfies a predicate.
    ///
    /// - Parameter predicate: Called with each element in index order until it returns `true`.
    /// - Returns: The index of the first match, or `nil` if no element matches.
    public func firstIndex(where predicate: (Element) -> Bool) -> Int? {
        indices.first { predicate(self[$0]) }
    }
}

extension InlineArray where Element: Equatable {
    /// Returns `true` if two arrays hold equal elements in the same order; otherwise, `false`.
    ///
    /// Structs that store an `InlineArray` call this from their manual `==`.
    ///
    /// - Parameter other: The array to compare with, which has the same type and so the same count.
    /// - Returns: `true` if every element equals the element at the same index in `other`; otherwise,
    ///   `false`.
    public func elementsEqual(_ other: Self) -> Bool {
        indices.allSatisfy { self[$0] == other[$0] }
    }
}
