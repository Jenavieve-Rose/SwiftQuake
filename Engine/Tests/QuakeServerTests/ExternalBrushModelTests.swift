// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeTestSupport
import QuakeVM
import Testing

@testable import QuakeServer

/// A solid entity may use a brush model from its own file, as the remaster's explosive boxes do
/// (`maps/b_explob.bsp`). `SV_HullForEntity` (world.c) takes the hulls of any model of type `mod_brush`.
@Suite("External brush models", .tags(.retailData), .enabled(if: RetailData.isAvailable))
struct ExternalBrushModelTests {
    /// Makes a solid entity that uses a precached brush model from its own file.
    ///
    /// - Parameters:
    ///   - level: The running level to add it to.
    ///   - prefix: The start of the model's path.
    ///   - origin: The entity's origin, in world units.
    /// - Returns: The new entity.
    private func addBox(to level: inout RetailServer, model prefix: String, at origin: SIMD3<Float>) throws -> EntityID
    {
        let models = level.server.runtime.levelBuiltins.modelPrecache
        let index = try #require(models.firstIndex { $0.hasPrefix(prefix) })
        let box = try level.server.machine.spawnEntity()
        level.server[box, \.moveType] = Float(MoveType.push.rawValue)
        level.server[box, \.solid] = Float(SolidKind.bsp.rawValue)
        level.server[box, \.modelIndex] = Float(index)
        level.server[box, \.maximum] = SIMD3(32, 32, 64)
        level.server[box, \.size] = SIMD3(32, 32, 64)
        level.server[box, \.origin] = origin
        try level.server.relink(box)
        return box
    }

    @Test("A shot stops at a solid entity whose model is a separate BSP file")
    func lineHitsTheModel() throws {
        var level = try RetailServer()
        try level.signOn()
        let start = level.server[EntityID(1), \.origin] + SIMD3(0, 0, 100)
        let box = try addBox(to: &level, model: "maps/b_", at: start + SIMD3(-16, 40, -12))
        let trace = try level.server.runtime.world.move(
            from: start, minimum: .zero, maximum: .zero, to: start + SIMD3(0, 60, 0), kind: .normal,
            passing: EntityID(1), in: level.server.machine.entities)
        #expect(trace.entity == box)
        #expect(trace.fraction < 1)
    }

    @Test("A model that isn't a brush model still stops the server, as in C")
    func aliasModelIsRefused() throws {
        var level = try RetailServer()
        try level.signOn()
        let start = level.server[EntityID(1), \.origin] + SIMD3(0, 0, 100)
        _ = try addBox(to: &level, model: "progs/", at: start + SIMD3(-16, 40, -12))
        #expect(throws: VirtualMachineError.Fault.self) {
            try level.server.runtime.world.move(
                from: start, minimum: .zero, maximum: .zero, to: start + SIMD3(0, 60, 0), kind: .normal,
                passing: EntityID(1), in: level.server.machine.entities)
        }
    }
}
