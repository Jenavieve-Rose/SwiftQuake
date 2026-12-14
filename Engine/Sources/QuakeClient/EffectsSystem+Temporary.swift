// SPDX-License-Identifier: GPL-2.0-or-later
// Temporary entities follow id Software's WinQuake cl_tent.c (CL_ParseTEnt, CL_ParseBeam, CL_UpdateTEnts).
import Foundation
import QuakeFoundation

extension EffectsSystem {
    /// The most beam segments drawn in one frame, and the room each beam slot reserves for entity numbers
    /// (`MAX_TEMP_ENTITIES`).
    ///
    /// It comes from the level's ``limits``: WinQuake's 64, or vkQuake's 256 under the extended profile.
    var maximumBeamSegments: Int { limits.temporaryEntities.capacity }

    /// The entity number that beam segments are numbered from, above server and static entities.
    ///
    /// It is 1,024 under WinQuake's limits, which have 600 server entities and 128 static ones. The extended
    /// profile has up to 32,000 server entities and a list of static ones that grows, so there it is
    /// 1,048,576 (2 to the power of 20). Each frame carries the value in ``RenderFrame/beamSegmentBase``.
    var beamSegmentBase: Int { limits.clientEntities.capacity > 1024 ? 1 << 20 : 1024 }

    /// Starts a temporary entity's effect and returns the sound it makes, if any.
    ///
    /// The client calls this for each `svc_temp_entity` message (`CL_ParseTEnt`). Impacts, explosions and
    /// splashes add particles and lights at once; a beam is stored and drawn by
    /// ``beamSegments(time:viewer:room:modelIndex:random:)`` for the next 0.2 seconds.
    ///
    /// ```swift
    /// let sound = effects.spawn(entity, time: state.time, random: &random)
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The effect the server asked for.
    ///   - time: The client time, in seconds.
    ///   - random: The shared random generator.
    /// - Returns: The sound to play at the effect, or `nil` when it has none.
    mutating func spawn(_ entity: TemporaryEntity, time: Double, random: inout QuakeRandomGenerator) -> LocalSound? {
        switch entity {
        case .impact(let kind, let origin):
            return impact(kind, at: origin, time: time, random: &random)
        case .explosion(let origin):
            explode(at: origin, time: time, random: &random)
            addExplosionLight(at: origin, time: time)
            return LocalSound(path: "weapons/r_exp3.wav", origin: origin)
        case .tarbabyExplosion(let origin):
            blobExplosion(at: origin, time: time, random: &random)
            return LocalSound(path: "weapons/r_exp3.wav", origin: origin)
        case .coloredExplosion(let origin, let colorStart, let colorLength):
            colouredExplosion(
                at: origin, colorStart: colorStart, colorLength: colorLength, time: time, random: &random)
            addExplosionLight(at: origin, time: time)
            return LocalSound(path: "weapons/r_exp3.wav", origin: origin)
        case .beam(let kind, let owner, let start, let end):
            startBeam(kind, owner: owner, from: start, to: end, time: time)
            return nil
        case .lavaSplash(let origin):
            lavaSplash(at: origin, time: time, random: &random)
            return nil
        case .teleportSplash(let origin):
            teleportSplash(at: origin, time: time, random: &random)
            return nil
        }
    }

    /// Adds the particles of a spike, nail or bullet hitting a surface, and returns its sound.
    ///
    /// A nail or bullet makes a few grey particles, a spike or a super spike also makes a `tink` or
    /// ricochet, and the wizard and knight spikes add their own colour and sound (`CL_ParseTEnt`).
    ///
    /// - Parameters:
    ///   - kind: The kind of impact; kinds that aren't an impact get a default puff.
    ///   - origin: Where the missile hit, in world units.
    ///   - time: The client time, in seconds.
    ///   - random: The shared random generator.
    /// - Returns: The sound to play, or `nil` for a kind with none.
    private mutating func impact(
        _ kind: TemporaryEntityKind, at origin: SIMD3<Float>, time: Double, random: inout QuakeRandomGenerator
    ) -> LocalSound? {
        let (color, count): (Int, Int) =
            switch kind {
            case .spike: (0, 10)
            case .wizardSpike: (20, 30)
            case .knightSpike: (226, 20)
            default: (0, 20)
            }
        runParticleEffect(at: origin, direction: .zero, count: count, color: color, time: time, random: &random)
        switch kind {
        case .wizardSpike: return LocalSound(path: "wizard/hit.wav", origin: origin)
        case .knightSpike: return LocalSound(path: "hknight/hit.wav", origin: origin)
        case .spike, .superSpike:
            if random.next() % 5 != 0 { return LocalSound(path: "weapons/tink1.wav", origin: origin) }
            let ricochet = random.next() & 3
            return LocalSound(path: "weapons/ric\(ricochet == 1 || ricochet == 2 ? ricochet : 3).wav", origin: origin)
        default: return nil
        }
    }

    /// Adds the light that flashes at an explosion: radius 350, fading at 300 units a second for 0.5 seconds.
    ///
    /// - Parameters:
    ///   - origin: The explosion's centre, in world units.
    ///   - time: The client time, in seconds.
    private mutating func addExplosionLight(at origin: SIMD3<Float>, time: Double) {
        let slot = allocateLight(key: 0, time: time)
        lights[slot].origin = origin
        lights[slot].radius = 350
        lights[slot].dieTime = Float(time + 0.5)
        lights[slot].decay = 300
    }

    /// Reuses the owner's beam, else an expired slot; drops the beam when all are busy (`CL_ParseBeam`).
    ///
    /// The beam lasts 0.2 seconds, so the server repeats the message to keep it alive. The level's limits set
    /// the number of slots: WinQuake's 24, or vkQuake's 32 under the extended profile (`MAX_BEAMS`).
    ///
    /// - Parameters:
    ///   - kind: Which beam model to draw.
    ///   - owner: The entity that fired the beam.
    ///   - start: The beam's first end, in world units.
    ///   - end: The beam's far end, in world units.
    ///   - time: The client time, in seconds.
    private mutating func startBeam(
        _ kind: BeamKind, owner: Int, from start: SIMD3<Float>, to end: SIMD3<Float>, time: Double
    ) {
        let slot =
            beams.firstIndex { $0?.entity == owner }
            ?? beams.firstIndex { beam in beam.map { Double($0.endTime) < time } ?? true }
        guard let slot else { return }
        beams[slot] = Beam(entity: owner, kind: kind, start: start, end: end, endTime: Float(time + 0.2))
    }

    /// Returns the model segments of every live beam (`CL_UpdateTEnts`); a beam the viewer fires starts at
    /// the viewer.
    ///
    /// Each beam is cut into segments 30 units apart along its length. A segment's model is turned to face
    /// along the beam and given a random roll. Segments get entity numbers from ``beamSegmentBase`` up, so
    /// they don't clash with server entities.
    ///
    /// ```swift
    /// visible += effects.beamSegments(
    ///     time: state.time, viewer: player, room: visibleEntityCapacity - visible.count,
    ///     modelIndex: { world.modelIndex(of: $0.modelPath) ?? 0 }, random: &random)
    /// ```
    ///
    /// - Parameters:
    ///   - time: The client time, in seconds; beams whose time has passed are skipped.
    ///   - viewer: The player's pose, whose beam is moved to start at the player's origin.
    ///   - room: How many more entities the frame can draw.
    ///   - modelIndex: Called once for each live beam with its ``BeamKind``; returns the index of the model its
    ///     segments draw in the frame's model list.
    ///   - random: The shared random generator, used for each segment's roll.
    /// - Returns: The segments, at most ``maximumBeamSegments`` and at most `room`.
    mutating func beamSegments(
        time: Double, viewer: EntityPose, room: Int, modelIndex: (BeamKind) -> Int,
        random: inout QuakeRandomGenerator
    ) -> [EntityPose] {
        var segments: [EntityPose] = []
        let limit = min(maximumBeamSegments, room)
        for slot in beams.indices {
            guard var beam = beams[slot], Double(beam.endTime) >= time else { continue }
            if beam.entity == viewer.id {
                beam.start = viewer.origin
                beams[slot] = beam
            }
            let span = beam.end - beam.start
            let orientation = Self.beamAngles(span)
            var remaining = ViewCalculator.length(span)
            let step = remaining > 0 ? span * (30 / remaining) : .zero
            var position = beam.start
            while remaining > 0 {
                guard segments.count < limit else { return segments }
                var segment = EntityPose(id: beamSegmentBase + slot * maximumBeamSegments + segments.count)
                segment.model = modelIndex(beam.kind)
                segment.origin = position
                segment.angles = SIMD3(orientation.x, orientation.y, Float(random.next() % 360))
                segments.append(segment)
                position += step
                remaining -= 30
            }
        }
        return segments
    }

    /// Returns the whole-degree pitch and yaw of a beam, each in 0..<360.
    ///
    /// - Parameter span: The vector from the beam's start to its end, in world units.
    /// - Returns: The pitch in `x` and the yaw in `y`, in degrees.
    private static func beamAngles(_ span: SIMD3<Float>) -> SIMD2<Float> {
        if span.x == 0 && span.y == 0 { return SIMD2(span.z > 0 ? 90 : 270, 0) }
        var yaw = Int(Double(atan2(span.y, span.x)) * 180 / Double.pi)
        if yaw < 0 { yaw += 360 }
        let horizontal = (span.x * span.x + span.y * span.y).squareRoot()
        var pitch = Int(Double(atan2(span.z, horizontal)) * 180 / Double.pi)
        if pitch < 0 { pitch += 360 }
        return SIMD2(Float(pitch), Float(yaw))
    }
}
