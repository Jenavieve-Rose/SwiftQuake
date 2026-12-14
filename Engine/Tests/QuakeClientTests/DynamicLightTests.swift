// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeFoundation
import Testing

@testable import QuakeClient

/// Dynamic lights follow `CL_AllocDlight` (cl_main.c), which clears a slot every time it hands one out.
struct DynamicLightTests {
    /// Gives off an entity's lights for one frame.
    ///
    /// - Parameters:
    ///   - effects: The flags the entity has this frame.
    ///   - system: The effects to add the lights to.
    ///   - time: The client time, in seconds.
    private func emit(_ effects: EntityEffects, into system: inout EffectsSystem, time: Double) {
        var random = QuakeRandomGenerator()
        var pose = EntityPose(id: 1)
        pose.effects = effects
        system.emit(for: pose, from: .zero, trail: nil, time: time, random: &random)
    }

    @Test("An entity's next light doesn't keep its muzzle flash's cut-off")
    func ownedSlotIsCleared() throws {
        var system = EffectsSystem()
        emit(.muzzleFlash, into: &system, time: 1)
        #expect(system.lights.first { $0.key == 1 }?.minimumLight == 32)
        emit(.dimLight, into: &system, time: 2)
        let light = try #require(system.lights.first { $0.key == 1 })
        #expect(light.minimumLight == 0)
        #expect(light.radius >= 200)
        #expect(system.lights.count { $0.key == 1 } == 1)
    }

    @Test("A light in the same frame as a muzzle flash replaces all of it")
    func laterLightInTheSameFrameWins() throws {
        var system = EffectsSystem()
        emit([.muzzleFlash, .dimLight], into: &system, time: 1)
        let light = try #require(system.lights.first { $0.key == 1 })
        #expect(light.minimumLight == 0)
        #expect(light.origin == .zero)
        #expect(light.dieTime == Float(1.001))
    }
}
