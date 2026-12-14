// SPDX-License-Identifier: GPL-2.0-or-later

/// The number of an edict, the engine's entity record.
///
/// Entity 0 is the world; the next `maxclients` entities belong to the players.
///
/// WinQuake stores entity references as byte offsets into its edict array; SwiftQuake stores
/// the entity number, so a reference never depends on the size of an edict.
///
/// An `EntityID` is one word in QuakeC memory (it conforms to `SingleWordValue`), so it reads and writes
/// `entity` fields and globals directly. Making one doesn't check that the number names an allocated edict;
/// ``EntityStore/validated(_:)`` does that for numbers that come from QuakeC.
///
/// ```swift
/// let player = EntityID(1)
/// if !player.isWorld, entities.contains(player) { origin = entities[player, fields.origin] }
/// ```
public struct EntityID: Hashable, Comparable, Sendable, SingleWordValue, CustomStringConvertible {
    /// Entity 0, the world.
    public static let world = EntityID(0)

    /// The entity's number: its position in the edict array, from 0 for the world.
    public let index: Int

    /// Creates a reference to the entity numbered `index`.
    ///
    /// - Parameter index: The entity's number. It isn't checked against the number of edicts.
    public init(_ index: Int) { self.index = index }

    /// Creates the reference that a word of QuakeC memory holds.
    ///
    /// - Parameter word: The entity number as stored in memory.
    init(word: UInt32) { index = Int(word) }

    /// The reference as the word that QuakeC memory stores.
    var word: UInt32 { UInt32(truncatingIfNeeded: index) }

    /// A Boolean value that indicates whether the entity is the world, entity 0.
    public var isWorld: Bool { index == 0 }
    public var description: String { String(index) }

    /// Returns `true` if a QuakeC definition of `type` may be read as an `EntityID`; otherwise, `false`.
    ///
    /// - Parameter type: The type of the QuakeC definition.
    /// - Returns: `true` only for the `entity` type.
    public static func canRepresent(_ type: QuakeCType) -> Bool { type == .entity }
    public static func < (lhs: EntityID, rhs: EntityID) -> Bool { lhs.index < rhs.index }
}
