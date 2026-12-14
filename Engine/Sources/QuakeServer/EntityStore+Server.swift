// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeVM

extension EntityStore {
    /// Returns an entity's `solid` field as a ``SolidKind``, or `nil` for a value no kind has.
    ///
    /// C compares the float with each constant, so a fractional value matches none of them.
    ///
    /// - Parameters:
    ///   - entity: The entity to read.
    ///   - fields: The offsets of the server's entity fields.
    /// - Returns: The kind, or `nil` if the field isn't a whole number that names one.
    func solid(_ entity: EntityID, _ fields: ServerFields) -> SolidKind? {
        Int32(exactly: self[entity, fields.solid]).flatMap(SolidKind.init(rawValue:))
    }

    /// Returns an entity's `movetype` field as a ``MoveType``, or `nil` for a value no type has.
    ///
    /// - Parameters:
    ///   - entity: The entity to read.
    ///   - fields: The offsets of the server's entity fields.
    /// - Returns: The type, or `nil` if the field isn't a whole number that names one.
    func moveType(_ entity: EntityID, _ fields: ServerFields) -> MoveType? {
        Int32(exactly: self[entity, fields.moveType]).flatMap(MoveType.init(rawValue:))
    }

    /// Returns an entity's `flags` field as a set of ``EntityFlags``.
    ///
    /// This is `(int)ent->v.flags`: the float is truncated to an integer, as C does.
    ///
    /// - Parameters:
    ///   - entity: The entity to read.
    ///   - fields: The offsets of the server's entity fields.
    /// - Returns: The flags that are set.
    func flags(_ entity: EntityID, _ fields: ServerFields) -> EntityFlags {
        EntityFlags(rawValue: self[entity, fields.flags].truncatedToInt32)
    }

    /// Stores a set of flags in an entity's `flags` field.
    ///
    /// - Parameters:
    ///   - flags: The flags to store, which replace all of the entity's flags.
    ///   - entity: The entity to change.
    ///   - fields: The offsets of the server's entity fields.
    mutating func setFlags(_ flags: EntityFlags, of entity: EntityID, _ fields: ServerFields) {
        self[entity, fields.flags] = Float(flags.rawValue)
    }
}
