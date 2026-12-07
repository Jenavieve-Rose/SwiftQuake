// SPDX-License-Identifier: GPL-2.0-or-later
// Builtins follow id Software's WinQuake pr_cmds.c (PF_*) and mathlib.c (AngleVectors, anglemod).
// C promotes float arguments of sin, atan2, sqrt and floor to double; the casts below keep that.
import Foundation
import QuakeFoundation

extension VirtualMachine {
    /// Runs a builtin the virtual machine implements itself: math, text and entity bookkeeping.
    /// Any other builtin throws `builtinUnavailable`.
    public mutating func performOwnBuiltin(_ builtin: Builtin) throws(VirtualMachineError.Fault) {
        switch builtin {
        case .makeVectors: try makeVectors(globals.argument(0))
        case .random:
            globals.setReturnValue(
                Float(random.next() & QuakeRandomGenerator.maximum) / Float(QuakeRandomGenerator.maximum))
        case .normalize, .vectorLength: performVectorLength(builtin)
        case .vectorToYaw: globals.setReturnValue(Self.yaw(of: globals.argument(0)))
        case .vectorToAngles: globals.setReturnValue(Self.angles(of: globals.argument(0)))
        case .roundToInteger:
            let value = Double(globals.argument(0, as: Float.self))
            globals.setReturnValue(Float((value > 0 ? value + 0.5 : value - 0.5).truncatedToInt32))
        case .floor: globals.setReturnValue(Float(Foundation.floor(Double(globals.argument(0, as: Float.self)))))
        case .ceiling: globals.setReturnValue(Float(Foundation.ceil(Double(globals.argument(0, as: Float.self)))))
        case .absoluteValue: globals.setReturnValue(abs(globals.argument(0, as: Float.self)))
        case .floatToString:
            globals.setReturnValue(strings.setTemporary(Self.text(of: globals.argument(0, as: Float.self))))
        case .vectorToString:
            globals.setReturnValue(strings.setTemporary(Self.text(of: globals.argument(0, as: SIMD3<Float>.self))))
        case .spawn: globals.setReturnValue(try spawnEntity())
        case .remove: try freeEntity(entities.validated(globals.argument(0)))
        case .find: globals.setReturnValue(try find())
        case .nextEntity: globals.setReturnValue(try nextEntity(after: globals.argument(0)))
        case .changeYaw: try changeYaw()
        case .traceOn, .traceOff: isTracing = builtin == .traceOn
        case .error: throw .programError(try variableString(from: 0))
        case .breakpoint: throw .programError("break statement")
        default: throw .builtinUnavailable(builtin)
        }
    }

    /// WinQuake's `PF_VarString`: the string arguments from `first` onward, joined.
    public func variableString(from first: Int) throws(VirtualMachineError.Fault) -> String {
        var text = ""
        for index in first..<max(first, argumentCount) {
            text += try strings.string(globals.argument(index))
        }
        return text
    }

    // MARK: Entities

    /// WinQuake's `ED_Alloc` at the current time.
    public mutating func spawnEntity() throws(VirtualMachineError.Fault) -> EntityID {
        try entities.allocate(at: time)
    }

    /// WinQuake's `ED_Free`: mark the entity free and reset the fields clients see.
    public mutating func freeEntity(_ entity: EntityID) {
        let fields = systemFields
        if let model = fields.model { entities[entity, model] = .empty }
        for scalar in [fields.takeDamage, fields.modelIndex, fields.colormap, fields.skin, fields.frame, fields.solid] {
            if let scalar { entities[entity, scalar] = 0 }
        }
        if let origin = fields.origin { entities[entity, origin] = .zero }
        if let angles = fields.angles { entities[entity, angles] = .zero }
        if let nextThink = fields.nextThink { entities[entity, nextThink] = -1 }
        entities.markFree(entity, at: time)
    }

    private func find() throws(VirtualMachineError.Fault) -> EntityID {
        let start = try entities.validated(globals.argument(0))
        let field = globals.argument(1, as: FieldReference.self)
        let match = globals.argument(2, as: StringReference.self)
        for index in (start.index + 1)..<entities.count {
            let candidate = EntityID(index)
            guard !entities.isFree(candidate) else { continue }
            let value = try entities.loadWords(of: candidate, fieldOffset: field.offset, count: 1)[0]
            if try strings.compare(StringReference(offset: Int(value)), match) == 0 { return candidate }
        }
        return .world
    }

    private func nextEntity(after entity: EntityID) throws(VirtualMachineError.Fault) -> EntityID {
        let start = try entities.validated(entity)
        let next = ((start.index + 1)..<entities.count).first { !entities.isFree(EntityID($0)) }
        return next.map(EntityID.init) ?? .world
    }

    /// PF_changeyaw: turn `self` toward `ideal_yaw` by at most `yaw_speed` degrees.
    private mutating func changeYaw() throws(VirtualMachineError.Fault) {
        let entity = try entities.validated(globals[require(systemGlobals.selfEntity, "self")])
        let anglesField = try require(systemFields.angles, "angles")
        var angles = entities[entity, anglesField]
        let current = Self.angleModulo(angles.y)
        let ideal = entities[entity, try require(systemFields.idealYaw, "ideal_yaw")]
        let speed = entities[entity, try require(systemFields.yawSpeed, "yaw_speed")]
        guard current != ideal else { return }
        var move = ideal - current
        if ideal > current {
            if move >= 180 { move -= 360 }
        } else if move <= -180 {
            move += 360
        }
        move = move > 0 ? min(move, speed) : max(move, -speed)
        angles.y = Self.angleModulo(current + move)
        entities[entity, anglesField] = angles
    }

    // MARK: Math

    /// AngleVectors: the forward, right and up vectors for pitch, yaw and roll in degrees.
    private mutating func makeVectors(_ angles: SIMD3<Float>) throws(VirtualMachineError.Fault) {
        func sineAndCosine(_ degrees: Float) -> (Float, Float) {
            let radians = Float(Double(degrees) * (Double.pi * 2 / 360))
            return (Float(sin(Double(radians))), Float(cos(Double(radians))))
        }
        let (sp, cp) = sineAndCosine(angles.x)
        let (sy, cy) = sineAndCosine(angles.y)
        let (sr, cr) = sineAndCosine(angles.z)
        globals[try require(systemGlobals.forward, "v_forward")] = SIMD3(cp * cy, cp * sy, -sp)
        globals[try require(systemGlobals.right, "v_right")] = SIMD3(
            -1 * sr * sp * cy + -1 * cr * -sy, -1 * sr * sp * sy + -1 * cr * cy, -1 * sr * cp)
        globals[try require(systemGlobals.up, "v_up")] = SIMD3(
            cr * sp * cy + -sr * -sy, cr * sp * sy + -sr * cy, cr * cp)
    }

    /// PF_vlen and PF_normalize share the length computation, summed in float and rooted in double.
    private mutating func performVectorLength(_ builtin: Builtin) {
        let vector = globals.argument(0, as: SIMD3<Float>.self)
        let squared = vector.x * vector.x + vector.y * vector.y + vector.z * vector.z
        let length = Float(sqrt(Double(squared)))
        guard builtin == .normalize else { return globals.setReturnValue(length) }
        globals.setReturnValue(length == 0 ? SIMD3<Float>.zero : vector * (1 / length))
    }

    static func yaw(of vector: SIMD3<Float>) -> Float {
        guard vector.x != 0 || vector.y != 0 else { return 0 }
        return wholeDegrees(atan2(Double(vector.y), Double(vector.x)))
    }

    static func angles(of vector: SIMD3<Float>) -> SIMD3<Float> {
        guard vector.x != 0 || vector.y != 0 else { return SIMD3(vector.z > 0 ? 90 : 270, 0, 0) }
        let forward = Float(sqrt(Double(vector.x * vector.x + vector.y * vector.y)))
        return SIMD3(wholeDegrees(atan2(Double(vector.z), Double(forward))), yaw(of: vector), 0)
    }

    /// Radians to whole degrees in 0..<360, truncating as the C `(int)` cast does.
    private static func wholeDegrees(_ radians: Double) -> Float {
        let degrees = Float((radians * 180 / Double.pi).truncatedToInt32)
        return degrees < 0 ? degrees + 360 : degrees
    }

    /// mathlib.c `anglemod`: wrap to 0..<360 in steps of 360/65536 degrees.
    static func angleModulo(_ degrees: Float) -> Float {
        let steps = (Double(degrees) * (65_536 / 360.0)).truncatedToInt32 & 65_535
        return Float(360.0 / 65_536 * Double(steps))
    }

    // MARK: Text

    /// PF_ftos: whole numbers print as integers, others with one decimal in a field of five.
    static func text(of value: Float) -> String {
        let whole = value.truncatedToInt32
        return Float(whole) == value ? String(whole) : String(format: "%5.1f", Double(value))
    }

    static func text(of vector: SIMD3<Float>) -> String {
        String(format: "'%5.1f %5.1f %5.1f'", Double(vector.x), Double(vector.y), Double(vector.z))
    }
}
