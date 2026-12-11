// SPDX-License-Identifier: GPL-2.0-or-later
// Temporary entities follow id Software's WinQuake cl_tent.c (CL_ParseTEnt, CL_ParseBeam, CL_UpdateTEnts).
import Foundation
import QuakeFoundation

extension EffectsSystem {
    /// The most beam segments drawn in one frame (`MAX_TEMP_ENTITIES`).
    var maximumBeamSegments: Int { limits.temporaryEntities.capacity }
    /// Segment entity numbers start here, above server and static entities.
    var beamSegmentBase: Int { limits.clientEntities.capacity > 1024 ? 1 << 20 : 1024 }

    /// Starts a temporary entity's effect and returns the sound it makes, if any.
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

    private mutating func addExplosionLight(at origin: SIMD3<Float>, time: Double) {
        let slot = allocateLight(key: 0, time: time)
        lights[slot].origin = origin
        lights[slot].radius = 350
        lights[slot].dieTime = Float(time + 0.5)
        lights[slot].decay = 300
    }

    /// Reuses the owner's beam, else an expired slot; drops the beam when all are busy (`CL_ParseBeam`).
    private mutating func startBeam(
        _ kind: BeamKind, owner: Int, from start: SIMD3<Float>, to end: SIMD3<Float>, time: Double
    ) {
        let slot =
            beams.firstIndex { $0?.entity == owner }
            ?? beams.firstIndex { beam in beam.map { Double($0.endTime) < time } ?? true }
        guard let slot else { return }
        beams[slot] = Beam(entity: owner, kind: kind, start: start, end: end, endTime: Float(time + 0.2))
    }

    /// The model segments of every live beam (`CL_UpdateTEnts`). A beam the viewer fires starts at the viewer.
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

    /// Whole-degree pitch and yaw of a beam, each in 0..<360.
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
