// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_move.c (SV_NewChaseDir, SV_FixCheckBottom).
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// `DI_NODIR`: no direction along an axis.
    private static let noDirection: Float = -1

    /// Picks a new walking direction for a monster that chases a goal, and stores it as the monster's
    /// ideal yaw.
    ///
    /// This is WinQuake's `SV_NewChaseDir` (`sv_move.c`). It tries, in order, the diagonal toward the
    /// goal, then each axis toward it (the nearer axis first, with a random choice that draws a number
    /// as C's `||` does), then the old direction, then any direction but straight back, then straight
    /// back. The first direction whose step succeeds is kept. When none does, the old direction stays
    /// and an entity with no ground below gets the partial-ground flag, as `SV_FixCheckBottom` does.
    ///
    /// - Parameters:
    ///   - actor: The monster that is choosing a direction.
    ///   - goal: The entity the monster is heading for.
    ///   - distance: How far each trial step moves, in world units.
    ///   - machine: The virtual machine that holds the entities and the random number generator.
    /// - Throws: `VirtualMachineError.Fault` when a trial step's collision test or a program call fails.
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

    /// Returns the yaw toward the goal along each axis.
    ///
    /// An axis with no direction, because the goal is within 10 units of it, holds `noDirection`.
    ///
    /// - Parameter delta: The goal's origin minus the actor's origin, in world units.
    /// - Returns: The yaw along x (0 or 180) in `x` and along y (90 or 270) in `y`.
    private static func axisDirections(toward delta: SIMD3<Float>) -> SIMD2<Float> {
        let alongX: Float = delta.x > 10 ? 0 : (delta.x < -10 ? 180 : noDirection)
        let alongY: Float = delta.y < -10 ? 270 : (delta.y > 10 ? 90 : noDirection)
        return SIMD2(alongX, alongY)
    }
}
