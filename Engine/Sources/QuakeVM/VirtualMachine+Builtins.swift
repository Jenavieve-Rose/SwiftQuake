// SPDX-License-Identifier: GPL-2.0-or-later
// Builtins follow id Software's WinQuake pr_cmds.c (PF_*) and mathlib.c (AngleVectors, anglemod).
// C promotes float arguments of sin, atan2, sqrt and floor to double; the casts below keep that.
import Foundation
import QuakeFoundation

extension VirtualMachine {
    /// Runs a builtin the virtual machine implements itself: math, text and entity bookkeeping.
    ///
    /// Any other builtin throws `builtinUnavailable`.
    ///
    /// The builtin reads its arguments from the machine's globals and writes any result to the return
    /// slot, as a QuakeC `call` does. A host that provides more builtins (precaching, printing, physics)
    /// handles those first and passes the rest here.
    ///
    /// - Parameter builtin: The builtin to run.
    /// - Throws: ``VirtualMachineError/Fault`` when an argument is invalid (for example an entity
    ///   number out of range), the program lacks a global or field the builtin needs, the program calls
    ///   `error` or `break`, or the builtin isn't one the machine implements itself.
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

    /// Returns the string arguments from `first` onward, joined into one string.
    ///
    /// This is WinQuake's `PF_VarString`. The arguments after the last one passed by the call are
    /// ignored, so the result is empty when `first` is at or past ``argumentCount``.
    ///
    /// - Parameter first: The index of the first argument to include; 0 is the first argument.
    /// - Returns: The arguments' text, concatenated in order.
    /// - Throws: ``VirtualMachineError/Fault/invalidString(_:)`` when an argument is not a valid string
    ///   reference.
    public func variableString(from first: Int) throws(VirtualMachineError.Fault) -> String {
        var text = ""
        for index in first..<max(first, argumentCount) {
            text += try strings.string(globals.argument(index))
        }
        return text
    }

    // MARK: Entities

    /// Allocates an entity at the machine's current time, as WinQuake's `ED_Alloc` does.
    ///
    /// - Returns: The new entity's number.
    /// - Throws: ``VirtualMachineError/Fault`` when the entity table has no free slot.
    public mutating func spawnEntity() throws(VirtualMachineError.Fault) -> EntityID {
        try entities.allocate(at: time)
    }

    /// Marks an entity free and resets the fields that clients see, as WinQuake's `ED_Free` does.
    ///
    /// The model, damage, model index, colormap, skin, frame and solid fields, the origin and the angles
    /// are cleared, and `nextthink` is set to -1. A field the program doesn't declare is skipped. The
    /// slot isn't reused until the entity table allows it (see ``EntityStore``).
    ///
    /// - Parameter entity: The entity to free.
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

    /// Returns the next entity after the start entity whose string field equals a value, as `PF_Find` does.
    ///
    /// The arguments are the entity to start after, the field to test, and the string to match. Free
    /// entities are skipped, and strings compare byte for byte.
    ///
    /// - Returns: The first matching entity, or the world entity (number 0) when none matches.
    /// - Throws: ``VirtualMachineError/Fault`` when the start entity is invalid, or a field or string
    ///   reference is out of range.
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

    /// Returns the first in-use entity after `entity`, as `PF_nextent` does.
    ///
    /// - Parameter entity: The entity to start after.
    /// - Returns: The next entity that isn't free, or the world entity (number 0) when there is none.
    /// - Throws: ``VirtualMachineError/Fault`` when `entity` isn't a valid entity number.
    private func nextEntity(after entity: EntityID) throws(VirtualMachineError.Fault) -> EntityID {
        let start = try entities.validated(entity)
        let next = ((start.index + 1)..<entities.count).first { !entities.isFree(EntityID($0)) }
        return next.map(EntityID.init) ?? .world
    }

    /// Turns `self` toward `ideal_yaw` by at most `yaw_speed` degrees, as `PF_changeyaw` does.
    ///
    /// The turn takes the shorter way round the circle, and the new yaw is wrapped to 0..<360.
    ///
    /// - Throws: ``VirtualMachineError/Fault`` when the program lacks `self`, `angles`, `ideal_yaw` or
    ///   `yaw_speed`, or `self` isn't a valid entity.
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

    /// Sets `v_forward`, `v_right` and `v_up` from pitch, yaw and roll, as `PF_makevectors` does with `AngleVectors`.
    ///
    /// - Parameter angles: The pitch (`x`), yaw (`y`) and roll (`z`), in degrees.
    /// - Throws: ``VirtualMachineError/Fault/missingDefinition(_:)`` when the program lacks `v_forward`,
    ///   `v_right` or `v_up`.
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

    /// Runs `vlen` or `normalize` on the first argument and sets the return value.
    ///
    /// `PF_vlen` and `PF_normalize` share the length computation, summed in float and rooted in double.
    /// Normalizing a zero vector returns the zero vector.
    ///
    /// - Parameter builtin: `.normalize` to return a unit vector; any other value returns the length.
    private mutating func performVectorLength(_ builtin: Builtin) {
        let vector = globals.argument(0, as: SIMD3<Float>.self)
        let squared = vector.x * vector.x + vector.y * vector.y + vector.z * vector.z
        let length = Float(sqrt(Double(squared)))
        guard builtin == .normalize else { return globals.setReturnValue(length) }
        globals.setReturnValue(length == 0 ? SIMD3<Float>.zero : vector * (1 / length))
    }

    /// Returns the yaw of a direction vector, as `PF_vectoyaw` does.
    ///
    /// ```swift
    /// VirtualMachine.yaw(of: SIMD3(0, 1, 0))  // 90
    /// ```
    ///
    /// - Parameter vector: The direction. Only `x` and `y` are used.
    /// - Returns: The yaw in whole degrees, 0..<360; 0 when `x` and `y` are both 0.
    static func yaw(of vector: SIMD3<Float>) -> Float {
        guard vector.x != 0 || vector.y != 0 else { return 0 }
        return wholeDegrees(atan2(Double(vector.y), Double(vector.x)))
    }

    /// Returns the pitch and yaw of a direction vector, as `PF_vectoangles` does.
    ///
    /// A vector with no horizontal part points straight up or down: 90 degrees of pitch if `z` is above
    /// zero, otherwise 270.
    ///
    /// - Parameter vector: The direction.
    /// - Returns: The pitch in `x` and yaw in `y`, in whole degrees; roll in `z` is always 0.
    static func angles(of vector: SIMD3<Float>) -> SIMD3<Float> {
        guard vector.x != 0 || vector.y != 0 else { return SIMD3(vector.z > 0 ? 90 : 270, 0, 0) }
        let forward = Float(sqrt(Double(vector.x * vector.x + vector.y * vector.y)))
        return SIMD3(wholeDegrees(atan2(Double(vector.z), Double(forward))), yaw(of: vector), 0)
    }

    /// Returns an angle in whole degrees in 0..<360, truncating as the C `(int)` cast does.
    ///
    /// - Parameter radians: The angle in radians.
    /// - Returns: The angle in degrees, with a negative result raised by 360.
    private static func wholeDegrees(_ radians: Double) -> Float {
        let degrees = Float((radians * 180 / Double.pi).truncatedToInt32)
        return degrees < 0 ? degrees + 360 : degrees
    }

    /// Returns an angle wrapped to 0..<360 in steps of 360/65536 degrees, as `anglemod` in `mathlib.c` does.
    ///
    /// - Parameter degrees: The angle in degrees, of any size.
    /// - Returns: The angle rounded down to a multiple of 360/65536, in 0..<360.
    static func angleModulo(_ degrees: Float) -> Float {
        let steps = (Double(degrees) * (65_536 / 360.0)).truncatedToInt32 & 65_535
        return Float(360.0 / 65_536 * Double(steps))
    }

    // MARK: Text

    /// Returns a number as `PF_ftos` prints it.
    ///
    /// Whole numbers print as integers, others with one decimal in a field of five.
    ///
    /// ```swift
    /// VirtualMachine.text(of: Float(3))  // "3"
    /// VirtualMachine.text(of: Float(2.5))  // "  2.5"
    /// ```
    ///
    /// - Parameter value: The number to print.
    /// - Returns: The text.
    static func text(of value: Float) -> String {
        let whole = value.truncatedToInt32
        return Float(whole) == value ? String(whole) : String(format: "%5.1f", Double(value))
    }

    /// Returns a vector as `PF_vtos` prints it: three numbers with one decimal each in single quotes.
    ///
    /// ```swift
    /// VirtualMachine.text(of: SIMD3<Float>(1, 2, 3))  // "'  1.0   2.0   3.0'"
    /// ```
    ///
    /// - Parameter vector: The vector to print.
    /// - Returns: The text.
    static func text(of vector: SIMD3<Float>) -> String {
        String(format: "'%5.1f %5.1f %5.1f'", Double(vector.x), Double(vector.y), Double(vector.z))
    }
}
