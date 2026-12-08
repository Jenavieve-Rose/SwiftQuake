// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeTestSupport
import QuakeVM
import Testing

@testable import QuakeServer

/// A6.2: a touch function that removes another trigger while the area walk is under way.
/// WinQuake kept a pointer to the next trigger and could follow it into freed memory.
@Suite("Touch removal", .tags(.retailData), .enabled(if: RetailData.isAvailable))
struct TouchRemovalTests {
    @Test("A trigger that kills the next one in the walk: the walk goes on and skips it")
    func removalDuringTouches() throws {
        var level = try RetailServer()
        try level.signOn()
        let player = EntityID(1)
        let killTarget = try level.program.field("killtarget", as: StringReference.self)
        let targetName = try level.program.field("targetname", as: StringReference.self)
        let touch = try #require(level.program.function(named: "multi_touch"))
        // A name no other entity uses as a target name: the world's class name.
        let key = level.server[EntityID.world, \.className]

        let origin = level.server[player, \.origin]
        var triggers: [EntityID] = []
        for _ in 0..<2 {
            let trigger = try level.server.spawnBox(at: origin, isFixed: true)
            level.server[trigger, \.solid] = Float(SolidKind.trigger.rawValue)
            level.server[trigger, \.touch] = touch
            try level.server.relink(trigger)
            triggers.append(trigger)
        }
        level.server.machine.entities[triggers[0], killTarget] = key
        level.server.machine.entities[triggers[1], targetName] = key
        level.server.recordsPlayerTouches = true
        // Both sit in one node's list, the killer first, so the victim is still ahead in the walk.
        let node = try #require(level.server.runtime.world.areas.nodes.first { $0.triggers.contains(triggers[0]) })
        let order = node.triggers.filter(triggers.contains)
        #expect(order == triggers)

        try level.server.touchTriggers(of: player)
        #expect(level.server.machine.entities.isFree(triggers[1]))
        #expect(level.server.playerTouches.contains(triggers[0]))
        #expect(!level.server.playerTouches.contains(triggers[1]))
    }
}
