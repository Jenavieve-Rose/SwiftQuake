// SPDX-License-Identifier: GPL-2.0-or-later

/// The number of an edict, the engine's entity record. Entity 0 is the world; the next
/// `maxclients` entities belong to the players.
///
/// WinQuake stores entity references as byte offsets into its edict array; SwiftQuake stores
/// the entity number, so a reference never depends on the size of an edict.
public struct EntityID: Hashable, Comparable, Sendable, SingleWordValue, CustomStringConvertible {
    public static let world = EntityID(0)
    public let index: Int

    public init(_ index: Int) { self.index = index }
    init(word: UInt32) { index = Int(word) }
    var word: UInt32 { UInt32(truncatingIfNeeded: index) }

    public var isWorld: Bool { index == 0 }
    public var description: String { String(index) }

    public static func canRepresent(_ type: QuakeCType) -> Bool { type == .entity }
    public static func < (lhs: EntityID, rhs: EntityID) -> Bool { lhs.index < rhs.index }
}
