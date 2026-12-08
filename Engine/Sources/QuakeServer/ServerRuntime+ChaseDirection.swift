// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_move.c (SV_NewChaseDir, SV_FixCheckBottom).
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// `DI_NODIR`: no direction along an axis.
    private static let noDirection: Float = -1

    /// `SV_NewChaseDir`: picks a new direction toward the goal: diagonally, then along each
    /// axis, then the old direction, then any direction but straight back, then straight back.
    mutating func newChaseDirection(
        _ actor: EntityID, toward goal: EntityID, distance: Float, machine: inout VirtualMachine
    ) throws(VirtualMachineError.Fault) {
        let oldIdealYaw = machine.entities[actor, fields.idealYaw]
        let oldDirection = CMath.angleModulo(Float((oldIdealYaw / 45).truncatedToInt32 &* 45))
        let turnaround = CMath.angleModulo(oldDirection - 180)
        let delta = machine.entities[goal, fields.origin] - machine.entities[actor, fields.origin]
        var directions = Self.axisDirections(toward: delta)
        func step(_ yaw: Float) throws(VirtualMachineError.Fault) -> Bool {
            try stepDirection(actor, yaw: yaw, distance: distance, machine: &machine)
        }
        // Try a direct route.
        if directions.x != Self.noDirection && directions.y != Self.noDirection {
            let diagonal: Float =
                directions.x == 0 ? (directions.y == 90 ? 45 : 315) : (directions.y == 90 ? 135 : 215)
            if diagonal != turnaround, try step(diagonal) { return }
        }
        // Try the other directions. C's `||` draws a random number every time.
        if machine.random.next() & 3 & 1 != 0 || delta.y.truncatedToInt32.magnitude > delta.x.truncatedToInt32.magnitude
        {
            directions = SIMD2(directions.y, directions.x)
        }
        for direction in [directions.x, directions.y] where direction != Self.noDirection && direction != turnaround {
            if try step(direction) { return }
        }
        // There is no direct path to the player, so pick another direction.
        if oldDirection != Self.noDirection, try step(oldDirection) { return }
        // Randomly determine where to search.
        let sweep: [Float] =
            machine.random.next() & 1 != 0
            ? stride(from: 0, through: 315, by: 45).map(Float.init)
            : stride(from: 315, through: 0, by: -45).map(Float.init)
        for direction in sweep where direction != turnaround {
            if try step(direction) { return }
        }
        if turnaround != Self.noDirection, try step(turnaround) { return }
        // Can't move: hold the old direction and, unless standing firmly, accept partial ground.
        machine.entities[actor, fields.idealYaw] = oldDirection
        if try !hasGroundBelow(actor, machine: machine) {  // `SV_FixCheckBottom`.
            var flags = machine.entities.flags(actor, fields)
            flags.insert(.partialGround)
            machine.entities.setFlags(flags, of: actor, fields)
        }
    }

    /// The yaw toward the goal along x (0 or 180) and along y (90 or 270), or no direction when
    /// within 10 units on that axis.
    private static func axisDirections(toward delta: SIMD3<Float>) -> SIMD2<Float> {
        let alongX: Float = delta.x > 10 ? 0 : (delta.x < -10 ? 180 : noDirection)
        let alongY: Float = delta.y < -10 ? 270 : (delta.y > 10 ? 90 : noDirection)
        return SIMD2(alongX, alongY)
    }
}
