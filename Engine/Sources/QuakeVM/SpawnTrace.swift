// SPDX-License-Identifier: GPL-2.0-or-later
// The format matches Reference/capture.c (Ref_SpawnEntity, Ref_SpawnComplete), line for line.
import QuakeFoundation

/// The spawn trace of a level, in the C reference's format, printed by `quaketool spawn` and
/// compared with the C engine by `Reference/verify_spawn.py`.
///
/// Without fields: one `entity` line per spawn function run, then the model and sound
/// precaches. With fields, also every builtin call and pointer store, the saved globals, every
/// field of every edict, the sign-on bytes and the light styles.
public struct SpawnTrace: Sendable {
    public let lines: [String]

    public init(_ level: SpawnedLevel, includesFields: Bool) {
        var lines = level.entities.map { "entity \($0.id) \($0.className)" }
        lines += level.modelPrecache.dropFirst().map { "model \($0)" }
        lines += level.soundPrecache.dropFirst().map { "sound \($0)" }
        if includesFields {
            lines += level.trace ?? []
            lines += Self.globals(of: level.machine)
            lines += Self.fields(of: level.machine)
            lines.append("signon " + level.signon.map { Self.hexadecimal($0) }.joined())
            lines += level.staticEntities.map(Self.line)
            lines += level.ambientSounds.map(Self.line)
            lines += level.lightStyles.keys.sorted().compactMap { style in
                level.lightStyles[style].map { "style \(style)=\($0)" }
            }
        }
        self.lines = lines
    }

    /// The trace as 8-bit text with a newline after every line.
    public var bytes: [UInt8] {
        lines.flatMap { (NetworkMessage.bytes(of: $0) ?? Array($0.utf8)) + [UInt8(ascii: "\n")] }
    }

    /// Saved globals, plus `self`, `time` and `mapname`, in definition order.
    private static func globals(of machine: VirtualMachine) -> [String] {
        machine.program.globalDefinitions
            .filter { $0.isSaved || ["self", "time", "mapname"].contains($0.name) }
            .map { "global \($0.name)=" + text(of: machine.globals.value(of: $0), in: machine) }
    }

    private static func fields(of machine: VirtualMachine) -> [String] {
        let definitions = machine.program.fieldDefinitions.filter { !$0.name.isEmpty }
        return machine.entities.ids.flatMap { entity in
            definitions.map { definition in
                "field \(entity) \(definition.name)="
                    + text(of: machine.entities.value(of: definition, for: entity), in: machine)
            }
        }
    }

    /// Strings print as text, entities as numbers, everything else as raw unsigned words.
    private static func text(of value: QuakeCValue, in machine: VirtualMachine) -> String {
        switch value {
        case .string(let reference): (try? machine.strings.string(reference)) ?? ""
        case .entity(let entity): String(entity.index)
        default: value.words.map(String.init).joined(separator: ",")
        }
    }

    /// A queued static entity, with floats as their raw bits, as `capture_vk.c` prints it.
    private static func line(_ state: StaticEntityState) -> String {
        "static model=\(state.modelIndex) frame=\(state.frame) colormap=\(state.colormap) skin=\(state.skin)"
            + " effects=\(state.effects) alpha=\(state.alpha) scale=\(state.scale)"
            + " colormod=\(state.colormod.x),\(state.colormod.y),\(state.colormod.z)"
            + " origin=\(bits(state.origin)) angles=\(bits(state.angles))"
    }

    private static func line(_ sound: AmbientSound) -> String {
        "ambient sound=\(sound.soundIndex) volume=\(sound.volume.bitPattern)"
            + " attenuation=\(sound.attenuation.bitPattern) origin=\(bits(sound.origin))"
    }

    private static func bits(_ vector: SIMD3<Float>) -> String {
        "\(vector.x.bitPattern),\(vector.y.bitPattern),\(vector.z.bitPattern)"
    }

    private static func hexadecimal(_ byte: UInt8) -> String {
        let digits = Array("0123456789abcdef")
        return String([digits[Int(byte >> 4)], digits[Int(byte & 0xf)]])
    }
}
