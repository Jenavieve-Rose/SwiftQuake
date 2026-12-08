// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeVM

extension EntityStore {
    /// `solid` as a kind; `nil` for a value no kind has. C compares the float with each constant.
    func solid(_ entity: EntityID, _ fields: ServerFields) -> SolidKind? {
        Int32(exactly: self[entity, fields.solid]).flatMap(SolidKind.init(rawValue:))
    }

    func moveType(_ entity: EntityID, _ fields: ServerFields) -> MoveType? {
        Int32(exactly: self[entity, fields.moveType]).flatMap(MoveType.init(rawValue:))
    }

    /// `(int)ent->v.flags`.
    func flags(_ entity: EntityID, _ fields: ServerFields) -> EntityFlags {
        EntityFlags(rawValue: self[entity, fields.flags].truncatedToInt32)
    }

    mutating func setFlags(_ flags: EntityFlags, of entity: EntityID, _ fields: ServerFields) {
        self[entity, fields.flags] = Float(flags.rawValue)
    }
}
