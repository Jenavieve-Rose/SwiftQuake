// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeClient
import QuakeFoundation
import Testing

@Suite("Demo playback")
struct DemoPlaybackTests {
    private static func demo(_ datagrams: [[UInt8]]) -> Data {
        var builder = DemoBuilder()
        for datagram in datagrams { builder.record(datagram) }
        return builder.data
    }

    /// The level start, then one record every tenth of a second until `last`.
    private static func steps(through last: Float, first: Float = 1.1, extra: [Float: [UInt8]] = [:]) -> Data {
        var datagrams = [DatagramBuilder.levelStart()]
        var time = first
        while time <= last + 0.001 {
            datagrams.append((extra[time] ?? []) + DatagramBuilder.step(time: time))
            time = (time * 10).rounded() / 10 + 0.1
        }
        return demo(datagrams)
    }

    @Test("A bad message inside a record names the file, record, command and byte offset, then playback stops")
    func badMessageInRecord() throws {
        var bad = DatagramBuilder()
        bad.time(1.1)
        bad.command(.lightStyle)
        bad.byte(99)
        bad.string("a")
        var builder = DemoBuilder()
        builder.record(DatagramBuilder.levelStart())
        let badRecordOffset = builder.nextRecordOffset
        builder.record(bad.bytes)
        let fixture = try ClientFixture(demos: ["bad.dem": builder.data])
        var player = try fixture.player("bad")

        let error = #expect(throws: MalformedDataError.self) { try player.playToEnd() }
        #expect(error?.file == "bad.dem")
        #expect(error?.section == "record 2, svc_lightstyle")
        // The header is 16 bytes and the time message 5, so the command byte is the 22nd of the record.
        let commandOffset = badRecordOffset + 16 + 5
        #expect(error?.offset == commandOffset, "\(String(describing: error))")
        #expect(player.ending == .failed)
        #expect(try player.advance(delta: DemoPlayer.frameTime) == nil)
    }

    @Test("Entities interpolate between messages, snap on teleports and turn the short way round")
    func interpolationAndTeleports() throws {
        let fixture = try ClientFixture(demos: [
            "move.dem": Self.demo([
                DatagramBuilder.levelStart(),
                DatagramBuilder.step(time: 1.1, x: 0, yaw: 350),
                DatagramBuilder.step(time: 1.2, x: 16, yaw: 10),
                DatagramBuilder.step(time: 1.3, x: 500, yaw: 10),
                DatagramBuilder.step(time: 1.4, x: 500, yaw: 10),
            ])
        ])
        var player = try fixture.player("move")
        let poses = try player.playToEnd().compactMap { $0.entities.first { $0.id == 1 } }

        #expect(poses.contains { $0.origin.x > 0 && $0.origin.x < 16 })
        #expect(!poses.contains { $0.origin.x > 16 && $0.origin.x < 500 })
        #expect(poses.contains { $0.origin.x == 500 })
        for pose in poses {
            let fromNorth = abs(remainder(Double(pose.angles.y), 360))
            #expect(fromNorth < 12, "yaw \(pose.angles.y) went the long way round")
        }
    }

    @Test("Timedemo reads one record per frame once signed on and never interpolates")
    func timedemoPacing() throws {
        let fixture = try ClientFixture(demos: ["pace.dem": Self.steps(through: 1.4)])
        var player = try fixture.player("pace", isTimedemo: true)
        var recordFrames: [Int] = []
        let observer = DemoPlayer.Observer(record: { _, frame in recordFrames.append(frame) }, message: { _, _, _ in })
        var frames = 0
        while let frame = try player.advance(delta: DemoPlayer.frameTime, observer: observer) {
            frames += 1
            #expect(frame.interpolationFraction == 1)
            #expect(player.client.time == player.client.serverTime)
        }
        // The level start and the first signed-on record share frame 1, as in CL_GetMessage.
        #expect(recordFrames == [1, 1, 2, 3, 4])
        #expect(frames == 4)
        #expect(player.ending == .endOfFile)

        var paced = try fixture.player("pace")
        #expect(try paced.playToEnd().count > 20)
    }

    @Test("An explosion's particles and light expire on time")
    func effectsExpire() throws {
        var explosion = DatagramBuilder()
        explosion.temporaryEntity(.explosion)
        let fixture = try ClientFixture(demos: ["boom.dem": Self.steps(through: 7.5, extra: [1.2: explosion.bytes])])
        var player = try fixture.player("boom")
        let frames = try player.playToEnd()

        let first = try #require(frames.firstIndex { !$0.particles.isEmpty })
        let start = frames[first].hud.time
        #expect(frames[first].particles.count == 1024)
        let light = try #require(frames[first].lights.first)
        #expect(light.radius > 300 && light.radius <= 350)
        for frame in frames[first...] {
            let age = frame.hud.time - start
            if age > 0.5 + 1e-3 { #expect(frame.lights.isEmpty, "light alive at \(age) s") }
            if age > 5 + 1e-3 { #expect(frame.particles.isEmpty, "particles alive at \(age) s") }
        }
        #expect(frames[first + 1].particles.count <= 1024)
        #expect(frames.last?.particles.isEmpty == true)
    }

    @Test("A missing map stops playback naming its path")
    func missingMap() throws {
        var start = DatagramBuilder()
        start.serverInfo(map: "absent")
        let fixture = try ClientFixture(demos: ["absent.dem": Self.demo([start.bytes])])
        var player = try fixture.player("absent")
        let error = #expect(throws: MalformedDataError.self) { try player.playToEnd() }
        #expect(error?.description.contains("maps/absent.bsp") == true, "\(String(describing: error))")
        #expect(player.ending == .failed)
    }

    @Test("A missing sound is reported and playback continues")
    func missingSound() throws {
        let start = DatagramBuilder.levelStart(sounds: ["present.wav", "absent.wav"])
        let fixture = try ClientFixture(
            demos: ["sounds.dem": Self.demo([start, DatagramBuilder.step(time: 1.1)])], sounds: ["present.wav"])
        var player = try fixture.player("sounds")
        let frames = try player.playToEnd()
        let world = try #require(player.client.world)
        #expect(world.missingSounds.count == 1 && world.missingSounds.first?.hasSuffix("absent.wav") == true)
        #expect(!frames.isEmpty && player.ending == .endOfFile)
    }

    @Test("A second map in one recording replaces the world, styles and stats")
    func secondMap() throws {
        let fixture = try ClientFixture()
        var player = try fixture.player("changelevel")
        var levels: [String] = []
        var styles: [String] = []
        var health: [Int] = []
        var generations: [Int] = []
        while let frame = try player.advance(delta: DemoPlayer.frameTime) {
            if levels.last != frame.world.levelName {
                levels.append(frame.world.levelName)
                generations.append(frame.world.generation)
                styles.append(player.client.lightStyles[0])
                health.append(frame.hud.stats[.health])
            }
        }
        #expect(levels == ["first", "second"])
        #expect(Set(generations).count == 2)
        #expect(styles == ["abc", "m"])
        #expect(health == [75, 50])
        #expect(player.ending == .disconnected)
    }

    @Test("A frame kept by a renderer is unchanged after the map changes")
    func snapshotsAreIndependent() throws {
        let fixture = try ClientFixture()
        var player = try fixture.player("changelevel")
        let kept = try #require(try player.advance(delta: DemoPlayer.frameTime))
        let entities = kept.entities
        let hud = kept.hud
        let palette = kept.palette
        _ = try player.playToEnd()

        #expect(player.client.world?.levelName == "second")
        #expect(kept.world.levelName == "first")
        #expect(kept.entities == entities && kept.hud == hud && kept.palette == palette)
        #expect(ReferenceFinder.classes(in: kept).isEmpty)
    }
}

/// Walks a value's stored properties looking for class instances, which a snapshot must not share.
enum ReferenceFinder {
    static func classes(in value: Any, depth: Int = 0) -> [String] {
        let mirror = Mirror(reflecting: value)
        if mirror.displayStyle == .class { return [String(describing: type(of: value))] }
        guard depth < 12 else { return [] }
        // Collections hold one element type, so a few elements stand for the rest.
        let children = mirror.displayStyle == .collection ? Array(mirror.children.prefix(4)) : Array(mirror.children)
        return children.flatMap { classes(in: $0.value, depth: depth + 1) }
    }
}
