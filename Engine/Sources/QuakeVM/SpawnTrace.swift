// SPDX-License-Identifier: GPL-2.0-or-later
// The format matches Reference/capture.c (Ref_SpawnEntity, Ref_SpawnComplete), line for line.
import QuakeFoundation

/// The spawn trace of a level, in the C reference's format, printed by `quaketool spawn` and
/// compared with the C engine by `Reference/verify_spawn.py`.
///
/// Without fields: one `entity` line per spawn function run, then the model and sound
/// precaches. With fields, also every builtin call and pointer store, the saved globals, every
/// field of every edict, the sign-on bytes and the light styles.
///
/// The trace is a list of text lines: ``lines`` for code that inspects them, and ``bytes`` for the same
/// text ready to write to a file or standard output. Strings in the trace are 8-bit Quake text.
///
/// ```swift
/// let level = try spawner.spawn(map, named: "e1m1")
/// let trace = SpawnTrace(level, includesFields: false)
/// FileHandle.standardOutput.write(Data(trace.bytes))
/// ```
public struct SpawnTrace: Sendable {
    /// The trace's lines, without line terminators, in the order they print.
    public let lines: [String]

    /// Creates the trace of a spawned level.
    ///
    /// - Parameters:
    ///   - level: The level after its entities spawned.
    ///   - includesFields: Whether to add the builtin-call trace, saved globals, every entity field,
    ///     the sign-on bytes and the light styles to the entity and precache lines.
    public init(_ level: SpawnedLevel, includesFields: Bool) {
        var lines = level.entities.map { "entity \($0.id) \($0.className)" }
        lines += level.modelPrecache.dropFirst().map { "model \($0)" }
        lines += level.soundPrecache.dropFirst().map { "sound \($0)" }
        if includesFields {
            lines += level.trace ?? []
            lines += Self.globals(of: level.machine)
            lines += Self.fields(of: level.machine)
            lines.append("signon " + level.signon.map { Self.hexadecimal($0) }.joined())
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

    /// Returns a `global` line for each saved global, plus `self`, `time` and `mapname`, in definition order.
    ///
    /// - Parameter machine: The virtual machine whose globals to print.
    /// - Returns: The lines, each of the form `global name=value`.
    private static func globals(of machine: VirtualMachine) -> [String] {
        machine.program.globalDefinitions
            .filter { $0.isSaved || ["self", "time", "mapname"].contains($0.name) }
            .map { "global \($0.name)=" + text(of: machine.globals.value(of: $0), in: machine) }
    }

    /// Returns a `field` line for every named field of every entity, entity by entity.
    ///
    /// - Parameter machine: The virtual machine whose entities to print.
    /// - Returns: The lines, each of the form `field entity name=value`.
    private static func fields(of machine: VirtualMachine) -> [String] {
        let definitions = machine.program.fieldDefinitions.filter { !$0.name.isEmpty }
        return machine.entities.ids.flatMap { entity in
            definitions.map { definition in
                "field \(entity) \(definition.name)="
                    + text(of: machine.entities.value(of: definition, for: entity), in: machine)
            }
        }
    }

    /// Returns the text of a value: strings as text, entities as numbers, everything else as raw unsigned words.
    ///
    /// - Parameters:
    ///   - value: The value to print.
    ///   - machine: The virtual machine whose string table resolves a string value.
    /// - Returns: The text. A string that can't be resolved prints as empty; words are joined by commas.
    private static func text(of value: QuakeCValue, in machine: VirtualMachine) -> String {
        switch value {
        case .string(let reference): (try? machine.strings.string(reference)) ?? ""
        case .entity(let entity): String(entity.index)
        default: value.words.map(String.init).joined(separator: ",")
        }
    }

    /// Returns a byte as two lower-case hexadecimal digits.
    ///
    /// For example, 10 gives `"0a"`.
    ///
    /// - Parameter byte: The byte to print.
    /// - Returns: A two-character string.
    private static func hexadecimal(_ byte: UInt8) -> String {
        let digits = Array("0123456789abcdef")
        return String([digits[Int(byte >> 4)], digits[Int(byte & 0xf)]])
    }
}
