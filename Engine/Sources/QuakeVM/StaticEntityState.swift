// SPDX-License-Identifier: GPL-2.0-or-later
// Follows vkQuake 1.37's sv_main.c (SV_BuildEntityState), pr_cmds.c (PF_sv_makestatic, PF_sv_ambientsound),
// protocol.h (entity_state_t, ENTALPHA_ENCODE, ENTSCALE_ENCODE), pr_edict.c (sv.effectsmask) and sv_main.c
// (SV_ReserveSignonSpace).
import QuakeFoundation

/// A static entity as vkQuake queues it under the extended profile (ledger L04): the entity's state when
/// QuakeC called `makestatic`, sent to each client at prespawn instead of being written into the sign-on.
public struct StaticEntityState: Equatable, Sendable {
    public var origin: SIMD3<Float>
    public var angles: SIMD3<Float>
    public var modelIndex: UInt16
    public var frame: UInt16
    public var effects: UInt32
    public var colormap: UInt8
    public var skin: UInt8
    /// `ENTSCALE_ENCODE`: 16 is a scale of 1.
    public var scale: UInt8
    /// `ENTALPHA_ENCODE`: 0 is the default, 1 invisible, 255 opaque.
    public var alpha: UInt8
    /// The tint times 32; 32 is no tint.
    public var colormod: SIMD3<UInt8>

    /// vkQuake's `nullentitystate`: a static still equal to it is never sent.
    public static let null = StaticEntityState(
        origin: .zero, angles: .zero, modelIndex: 0, frame: 0, effects: 0, colormap: 0, skin: 0, scale: defaultScale,
        alpha: 0, colormod: SIMD3(repeating: 32))

    static let defaultScale: UInt8 = 16
    static let invisible: UInt8 = 1
}

/// An ambient sound as vkQuake queues it under the extended profile (ledger L04).
public struct AmbientSound: Equatable, Sendable {
    public var origin: SIMD3<Float>
    public var soundIndex: Int
    public var volume: Float
    public var attenuation: Float
}

extension LevelBuiltins {
    /// The re-release's light effects that vkQuake masks out of `effects` unless the progs define them.
    private static let rereleaseLightEffects: Int32 = 16 | 32 | 64

    /// sv.effectsmask: every bit for the re-release progs, which define `EF_QUADLIGHT` and `EF_PENTLIGHT`
    /// (or `EF_PENTALIGHT`) as float globals of 16 and 32.
    static func effectsMask(_ program: QuakeProgram) -> Int32 {
        func has(_ name: String, _ value: Float) -> Bool {
            guard let definition = program.globalDefinition(named: name), definition.type == .float,
                program.initialGlobals.indices.contains(definition.offset)
            else { return false }
            return Float(bitPattern: program.initialGlobals[definition.offset]) == value
        }
        let rerelease = has("EF_QUADLIGHT", 16) && (has("EF_PENTLIGHT", 32) || has("EF_PENTALIGHT", 32))
        return rerelease ? -1 : ~rereleaseLightEffects
    }

    /// SV_BuildEntityState for a static entity, which never uses the predicted think position.
    func entityState(of entity: EntityID, in machine: VirtualMachine) throws(VirtualMachineError.Fault)
        -> StaticEntityState
    {
        let entities = machine.entities
        func float(_ field: EntityField<Float>?, _ name: String) throws(VirtualMachineError.Fault) -> Float {
            entities[entity, try require(field, name)]
        }
        /// A field the progs or the engine define, read as a float whatever its declared type, as
        /// GetEdictFieldValue does; `nil` when nobody defines it.
        func extra(_ name: String, component: Int = 0) -> Float? {
            machine.program.fieldDefinition(named: name).map { definition in
                let word = FieldDefinition(
                    name: name, type: .float, offset: definition.offset + component, isSaved: false)
                return Float(bitPattern: entities.value(of: word, for: entity).words[0])
            }
        }
        let alpha = extra("alpha").map(Self.encodedAlpha) ?? 0
        let tint = (0..<3).map { extra("colormod", component: $0) ?? 0 }
        let colormod =
            tint.contains { $0 != 0 }
            ? SIMD3(tint.map { UInt8(truncatingIfNeeded: ($0 * 32).truncatedToInt32) })
            : SIMD3(repeating: 32)
        var effects = UInt32(bitPattern: try float(fields.effects, "effects").truncatedToInt32 & effectsMask)
        if let flags = extra("modelflags") { effects |= UInt32(bitPattern: flags.truncatedToInt32) << 24 }
        return StaticEntityState(
            origin: entities[entity, try require(fields.origin, "origin")],
            angles: entities[entity, try require(fields.angles, "angles")],
            modelIndex: UInt16(truncatingIfNeeded: try float(fields.modelIndex, "modelindex").truncatedToInt32),
            frame: UInt16(truncatingIfNeeded: try float(fields.frame, "frame").truncatedToInt32),
            effects: effects,
            colormap: UInt8(truncatingIfNeeded: try float(fields.colormap, "colormap").truncatedToInt32),
            skin: UInt8(truncatingIfNeeded: try float(fields.skin, "skin").truncatedToInt32),
            scale: extra("scale").map(Self.encodedScale) ?? StaticEntityState.defaultScale,
            alpha: alpha, colormod: colormod)
    }

    /// ENTALPHA_ENCODE: 0 stays the default; anything else maps 0...1 onto 1...255, rounded.
    static func encodedAlpha(_ alpha: Float) -> UInt8 {
        guard alpha != 0 else { return 0 }
        return UInt8(Int32(min(max(alpha * 254 + 1, 1), 255) + 0.5))
    }

    /// ENTSCALE_ENCODE: 0 is a scale of 1; anything else is 4.4 fixed point, clamped to 1...255.
    static func encodedScale(_ scale: Float) -> UInt8 {
        guard scale != 0 else { return StaticEntityState.defaultScale }
        return UInt8(min(max((Float(StaticEntityState.defaultScale) * scale).truncatedToInt32, 1), 255))
    }
}

extension LevelBuiltins {
    /// `SIGNON_SIZE`: vkQuake's sign-on buffers hold 31,500 bytes each, so a QuakeSpasm client's 32,000-byte
    /// datagram can take one.
    public static let signonBufferSize = 31500

    /// `SV_ReserveSignonSpace`: starts a new sign-on buffer when `bytes` more would not fit in the current one.
    mutating func reserveSignonSpace(_ bytes: Int) {
        if signon.count - signonBufferStarts[signonBufferStarts.count - 1] + bytes > Self.signonBufferSize {
            signonBufferStarts.append(signon.count)
        }
    }

    /// The sign-on cut into vkQuake's buffers.
    public var signonBuffers: [ArraySlice<UInt8>] {
        let bytes = signon.bytes
        return signonBufferStarts.indices.map { index in
            let end = index + 1 < signonBufferStarts.count ? signonBufferStarts[index + 1] : bytes.count
            return bytes[signonBufferStarts[index]..<end]
        }
    }
}
