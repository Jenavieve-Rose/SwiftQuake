// SPDX-License-Identifier: GPL-2.0-or-later

// Fixed-size disk fields (light styles, ambient levels, hull roots, mip levels, palettes) are `InlineArray`s.
// The standard library gives them neither `Equatable` nor a `Sequence` before macOS 27, so these fill the gap.
extension InlineArray {
    /// The elements in order, as an `Array`.
    public var elements: [Element] { indices.map { self[$0] } }

    /// Whether every element satisfies a predicate, checked in index order.
    public func allSatisfy<E: Error>(_ predicate: (Element) throws(E) -> Bool) throws(E) -> Bool {
        for index in indices where try !predicate(self[index]) { return false }
        return true
    }

    /// The index of the first element that satisfies a predicate.
    public func firstIndex(where predicate: (Element) -> Bool) -> Int? {
        indices.first { predicate(self[$0]) }
    }
}

extension InlineArray where Element: Equatable {
    /// Element-wise equality, for the manual `==` of structs that store an `InlineArray`.
    public func elementsEqual(_ other: Self) -> Bool {
        indices.allSatisfy { self[$0] == other[$0] }
    }
}
