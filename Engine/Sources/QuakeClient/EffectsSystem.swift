// SPDX-License-Identifier: GPL-2.0-or-later
// Particle storage and motion follow id Software's WinQuake r_part.c (R_DrawParticles); lights and beams
// follow cl_main.c (CL_AllocDlight, CL_DecayLights) and cl_tent.c.
import QuakeFoundation

/// A particle as the renderer draws it: one palette-coloured point.
public struct Particle: Sendable, Equatable, Codable {
    public var origin: SIMD3<Float>
    public var color: Int
}

/// A light the client spawns for muzzle flashes, explosions and glowing entities (`dlight_t`).
public struct DynamicLight: Sendable, Equatable, Codable {
    /// The entity that owns the light, or 0 for a light anyone may replace.
    public var key = 0
    public var origin = SIMD3<Float>.zero
    public var radius: Float = 0
    /// Light added even outside the radius, as a muzzle flash brightens the whole view.
    public var minimumLight: Float = 0
    /// Radius lost per second.
    public var decay: Float = 0
    /// Client time after which the light is gone; stored in single precision as in C.
    public var dieTime: Float = 0
}

/// Particles, dynamic lights and beams: the client-side effects that live for a moment and then expire.
struct EffectsSystem: Sendable {
    /// How a particle moves and recolours each frame (`ptype_t`).
    enum Behaviour: Sendable {
        case fixed, fire, explode, fadingExplode, blob, spreadingBlob, gravity
    }

    struct ActiveParticle: Sendable {
        var particle: Particle
        var velocity: SIMD3<Float>
        var dieTime: Float
        var behaviour: Behaviour
        /// Position along the colour ramp.
        var ramp: Float = 0
        /// How far it moved at the end of the last frame.
        var step = SIMD3<Float>.zero
    }

    struct Beam: Sendable {
        var entity: Int
        var kind: BeamKind
        var start: SIMD3<Float>
        var end: SIMD3<Float>
        var endTime: Float
    }

    static let explosionRamp = [111, 109, 107, 105, 103, 101, 99, 97]
    static let fadingExplosionRamp = [111, 110, 109, 108, 107, 106, 104, 102]
    static let fireRamp = [109, 107, 6, 5, 4, 3]

    /// Oldest first. WinQuake's linked list draws them newest first.
    var particles: [ActiveParticle] = []
    /// The level's caps on particles, lights, beams and beam segments: WinQuake's, or vkQuake's under the extended
    /// profile.
    private(set) var limits = EngineLimits.classic
    var lights = [DynamicLight](repeating: DynamicLight(), count: EngineLimits.classic.dynamicLights.capacity)
    var beams: [Beam?] = Array(repeating: nil, count: EngineLimits.classic.beams.capacity)
    /// Alternates the side tracer particles drift to.
    var tracerCount = 0
    /// The bright-field sphere's per-normal spin rates, drawn from the random generator on first use.
    var brightFieldRates: [SIMD3<Float>] = []

    var hasParticleRoom: Bool { particles.count < limits.particles.capacity }

    /// Clears everything for a new level (`CL_ClearState`, `R_ClearParticles`), sized for its profile.
    mutating func removeAll(limits: EngineLimits = .classic) {
        self.limits = limits
        particles.removeAll()
        lights = Array(repeating: DynamicLight(), count: limits.dynamicLights.capacity)
        beams = Array(repeating: nil, count: limits.beams.capacity)
    }

    mutating func addParticle(
        _ origin: SIMD3<Float>, velocity: SIMD3<Float> = .zero, color: Int, dieTime: Double, behaviour: Behaviour,
        ramp: Float = 0
    ) {
        let particle = Particle(origin: origin, color: color & 0xff)
        particles.append(
            ActiveParticle(
                particle: particle, velocity: velocity, dieTime: Float(dieTime), behaviour: behaviour, ramp: ramp))
    }

    /// Takes the light owned by `key`, else an expired one, else the first (`CL_AllocDlight`).
    mutating func allocateLight(key: Int, time: Double) -> Int {
        if key != 0, let owned = lights.firstIndex(where: { $0.key == key }) { return owned }
        let slot = lights.firstIndex { Double($0.dieTime) < time } ?? 0
        lights[slot] = DynamicLight(key: key)
        return slot
    }

    /// Removes expired particles, returns what is drawn this frame, then moves every particle.
    mutating func advanceParticles(time: Double, frameTime: Float) -> [ActiveParticle] {
        particles.removeAll { Double($0.dieTime) < time }
        let drawn = Array(particles.reversed())
        for index in particles.indices {
            Self.move(&particles[index], frameTime: frameTime)
        }
        return drawn
    }

    /// The lights that shine this frame, before they decay.
    func shiningLights(time: Double) -> [DynamicLight] {
        lights.filter { Double($0.dieTime) >= time && $0.radius != 0 }
    }

    /// Shrinks every live light by its decay rate (`CL_DecayLights`).
    mutating func decayLights(time: Double, frameTime: Float) {
        for index in lights.indices where Double(lights[index].dieTime) >= time && lights[index].radius != 0 {
            lights[index].radius = max(0, lights[index].radius - frameTime * lights[index].decay)
        }
    }

    private static func move(_ particle: inout ActiveParticle, frameTime: Float) {
        particle.step = particle.velocity * frameTime
        particle.particle.origin += particle.step
        let gravity = frameTime * 40  // sv_gravity 800 × 0.05.
        let drag = 4 * frameTime
        switch particle.behaviour {
        case .fixed:
            break
        case .fire:
            advanceRamp(&particle, by: frameTime * 5, ramp: fireRamp)
            particle.velocity.z += gravity
        case .explode:
            advanceRamp(&particle, by: frameTime * 10, ramp: explosionRamp)
            particle.velocity += particle.velocity * drag
            particle.velocity.z -= gravity
        case .fadingExplode:
            advanceRamp(&particle, by: frameTime * 15, ramp: fadingExplosionRamp)
            particle.velocity -= particle.velocity * frameTime
            particle.velocity.z -= gravity
        case .blob:
            particle.velocity += particle.velocity * drag
            particle.velocity.z -= gravity
        case .spreadingBlob:
            particle.velocity.x -= particle.velocity.x * drag
            particle.velocity.y -= particle.velocity.y * drag
            particle.velocity.z -= gravity
        case .gravity:
            particle.velocity.z -= gravity
        }
    }

    /// Moves along a colour ramp; past its end the particle dies at the next frame.
    private static func advanceRamp(_ particle: inout ActiveParticle, by step: Float, ramp: [Int]) {
        particle.ramp += step
        if particle.ramp >= Float(ramp.count) {
            particle.dieTime = -1
        } else {
            particle.particle.color = ramp[Int(particle.ramp)]
        }
    }
}
