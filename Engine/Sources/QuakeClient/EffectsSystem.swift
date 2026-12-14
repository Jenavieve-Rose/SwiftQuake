// SPDX-License-Identifier: GPL-2.0-or-later
// Particle storage and motion follow id Software's WinQuake r_part.c (R_DrawParticles); lights and beams
// follow cl_main.c (CL_AllocDlight, CL_DecayLights) and cl_tent.c.
import QuakeFoundation

/// A particle as the renderer draws it: one palette-coloured point.
///
/// ``EffectsSystem`` keeps the particles' motion and lifetime in its own records and hands the renderer
/// only these two values for each particle that is drawn this frame.
///
/// ```swift
/// let spark = Particle(origin: SIMD3(0, 0, 32), color: 111)
/// ```
public struct Particle: Sendable, Equatable, Codable {
    /// The particle's position in the world, in world units.
    public var origin: SIMD3<Float>

    /// The particle's index in the 256-colour palette.
    public var color: Int
}

/// A light the client spawns for muzzle flashes, explosions and glowing entities (`dlight_t`).
///
/// The client keeps these in ``EffectsSystem``, which has 32 slots for them, or 64 in a level under the
/// extended profile (`MAX_DLIGHTS`). A light is live while the client's time hasn't passed ``dieTime`` and
/// its ``radius`` isn't 0; a light with an entity as its ``key`` is replaced by that entity's next light
/// instead of using up a second slot.
///
/// ```swift
/// var light = DynamicLight(key: entity.id)
/// light.origin = entity.origin
/// light.radius = 200
/// light.dieTime = Float(time + 0.1)
/// ```
public struct DynamicLight: Sendable, Equatable, Codable {
    /// The entity that owns the light, or 0 for a light anyone may replace.
    public var key = 0

    /// The light's position in the world, in world units.
    public var origin = SIMD3<Float>.zero

    /// How far the light reaches, in world units; a radius of 0 means the light is off.
    public var radius: Float = 0

    /// The least light worth adding to a surface: 32 for a muzzle flash, and 0 for other lights
    /// (`minlight`).
    ///
    /// A renderer adds nothing where this light would contribute less, so a larger value makes the light
    /// reach less far than its ``radius``.
    public var minimumLight: Float = 0

    /// Radius lost per second, in world units; 0 for a light that keeps its radius until it dies.
    public var decay: Float = 0
    /// Client time after which the light is gone; stored in single precision as in C.
    public var dieTime: Float = 0
}

/// Particles, dynamic lights and beams: the client-side effects that live for a moment and then expire.
///
/// The client owns one of these. Server messages and moving entities feed it: the emitters in
/// `EffectsSystem+Particles.swift` and `EffectsSystem+Entities.swift` add particles and lights, and
/// ``spawn(_:time:random:)`` starts temporary entities, including beams. Each frame the client calls
/// ``advanceParticles(time:frameTime:)`` for the particles to draw, ``shiningLights(time:)`` and
/// ``decayLights(time:frameTime:)`` for the lights, and ``beamSegments(time:viewer:room:modelIndex:random:)``
/// for the beams.
///
/// Each pool has a capacity that ``removeAll(limits:)`` sets when a level starts: WinQuake's, or vkQuake's
/// larger one under the extended profile (see ``limits``). When a pool is full, a new particle or beam is
/// dropped and a new light takes the first light's slot.
///
/// ```swift
/// var effects = EffectsSystem()
/// effects.explode(at: origin, time: state.time, random: &random)
/// let drawn = effects.advanceParticles(time: state.time, frameTime: Float(delta))
/// ```
struct EffectsSystem: Sendable {
    /// How a particle moves and recolours each frame (`ptype_t`).
    ///
    /// ``EffectsSystem/move(_:frameTime:)`` applies the behaviour once a frame, after the particle has
    /// moved by its velocity. Gravity is 40 units a second squared (WinQuake's `sv_gravity` of 800 times
    /// 0.05).
    enum Behaviour: Sendable {
        /// Moves at a constant velocity and never changes colour (`pt_static`).
        case fixed

        /// Climbs the ``EffectsSystem/fireRamp`` colours and rises, as smoke and flames do (`pt_fire`).
        case fire

        /// Cools through ``EffectsSystem/explosionRamp`` while its velocity grows and gravity pulls it down
        /// (`pt_explode`).
        case explode

        /// Cools through ``EffectsSystem/fadingExplosionRamp`` while its velocity slows and gravity pulls it
        /// down (`pt_explode2`).
        case fadingExplode

        /// Keeps its colour while its velocity grows and gravity pulls it down (`pt_blob`).
        case blob

        /// Keeps its colour while its horizontal velocity slows and gravity pulls it down (`pt_blob2`).
        case spreadingBlob

        /// Keeps its colour and velocity except that gravity pulls it down (`pt_grav`).
        case gravity
    }

    /// A live particle: what is drawn, plus the state that moves it.
    ///
    /// ``EffectsSystem/advanceParticles(time:frameTime:)`` removes it once the client's time passes
    /// ``dieTime`` and hands the renderer its ``particle`` until then.
    struct ActiveParticle: Sendable {
        /// The position and colour the renderer draws.
        var particle: Particle

        /// How far the particle travels each second, in world units.
        var velocity: SIMD3<Float>

        /// The client time after which the particle is gone, in seconds, in single precision as in C.
        var dieTime: Float

        /// How the particle's velocity and colour change each frame.
        var behaviour: Behaviour

        /// Position along the colour ramp.
        var ramp: Float = 0
        /// How far it moved at the end of the last frame.
        var step = SIMD3<Float>.zero
    }

    /// A lightning or grappling beam that is drawn until ``endTime``.
    ///
    /// ``EffectsSystem/beamSegments(time:viewer:room:modelIndex:random:)`` turns each live beam into model
    /// segments every frame. A slot is reused for the same ``entity``'s next beam.
    struct Beam: Sendable {
        /// The entity that fired the beam, whose number the beam slot is reused by.
        var entity: Int

        /// Which model the beam's segments draw.
        var kind: BeamKind

        /// The beam's first end, in world units.
        var start: SIMD3<Float>

        /// The beam's far end, in world units.
        var end: SIMD3<Float>

        /// The client time after which the beam is gone, in seconds, in single precision as in C.
        var endTime: Float
    }

    /// The palette indices an exploding particle cools through, from bright to dark.
    static let explosionRamp = [111, 109, 107, 105, 103, 101, 99, 97]

    /// The palette indices a fading explosion particle cools through, from bright to dark.
    static let fadingExplosionRamp = [111, 110, 109, 108, 107, 106, 104, 102]

    /// The palette indices a fire or smoke particle passes through, in order.
    static let fireRamp = [109, 107, 6, 5, 4, 3]

    /// The live particles, oldest first.
    ///
    /// WinQuake's linked list draws them newest first, so ``advanceParticles(time:frameTime:)`` returns them
    /// in the reverse of this order. There are never more than ``limits`` allows (see ``hasParticleRoom``).
    var particles: [ActiveParticle] = []

    /// The level's caps on particles, lights, beams and beam segments: WinQuake's, or vkQuake's under the
    /// extended profile.
    ///
    /// ``removeAll(limits:)`` sets them when a level starts. Until then they are WinQuake's.
    ///
    /// - Particles (`MAX_PARTICLES`): 2,048, or 16,384 under the extended profile.
    /// - Dynamic lights (`MAX_DLIGHTS`): 32, or 64.
    /// - Beams (`MAX_BEAMS`): 24, or 32.
    /// - Beam segments in a frame (`MAX_TEMP_ENTITIES`): 64, or 256.
    private(set) var limits = EngineLimits.classic

    /// The dynamic light slots, reused by ``allocateLight(key:time:)``.
    ///
    /// The number of slots is the level's cap, 32 or 64 (see ``limits``). It changes only when a level starts.
    var lights = [DynamicLight](repeating: DynamicLight(), count: EngineLimits.classic.dynamicLights.capacity)

    /// The beam slots; `nil` marks a slot that has not held a beam since the level started.
    ///
    /// The number of slots is the level's cap, 24 or 32 (see ``limits``). It changes only when a level starts.
    var beams: [Beam?] = Array(repeating: nil, count: EngineLimits.classic.beams.capacity)

    /// Alternates the side tracer particles drift to.
    var tracerCount = 0
    /// The bright-field sphere's per-normal spin rates, drawn from the random generator on first use.
    var brightFieldRates: [SIMD3<Float>] = []

    /// A Boolean value that indicates whether another particle fits under the level's cap (see ``limits``).
    var hasParticleRoom: Bool { particles.count < limits.particles.capacity }

    /// Clears everything for a new level, and sizes the pools for its profile (`CL_ClearState`,
    /// `R_ClearParticles`).
    ///
    /// ```swift
    /// effects.removeAll(limits: (levelProfile ?? .classic).limits)
    /// ```
    ///
    /// - Parameter limits: The caps of the profile the level runs under. The default is WinQuake's.
    mutating func removeAll(limits: EngineLimits = .classic) {
        self.limits = limits
        particles.removeAll()
        lights = Array(repeating: DynamicLight(), count: limits.dynamicLights.capacity)
        beams = Array(repeating: nil, count: limits.beams.capacity)
    }

    /// Adds a live particle, if you have checked ``hasParticleRoom``.
    ///
    /// The emitters check ``hasParticleRoom`` before they draw random numbers for a particle, so that a full
    /// pool stops them in the same place WinQuake does. This method doesn't check.
    ///
    /// - Parameters:
    ///   - origin: The particle's starting position, in world units.
    ///   - velocity: The starting velocity, in world units a second.
    ///   - color: The starting palette index; only the low eight bits are kept.
    ///   - dieTime: The client time after which the particle is removed, in seconds.
    ///   - behaviour: How the particle moves and recolours.
    ///   - ramp: The starting position along the behaviour's colour ramp, where it has one.
    mutating func addParticle(
        _ origin: SIMD3<Float>, velocity: SIMD3<Float> = .zero, color: Int, dieTime: Double, behaviour: Behaviour,
        ramp: Float = 0
    ) {
        let particle = Particle(origin: origin, color: color & 0xff)
        particles.append(
            ActiveParticle(
                particle: particle, velocity: velocity, dieTime: Float(dieTime), behaviour: behaviour, ramp: ramp))
    }

    /// Returns the slot of the light to use for `key`: the one it owns, else an expired one, else the first
    /// (`CL_AllocDlight`).
    ///
    /// The slot is reset to a blank light that keeps `key`, even when `key` already owned it, so the caller
    /// fills in every field it wants.
    ///
    /// ```swift
    /// let slot = allocateLight(key: pose.id, time: time)
    /// lights[slot].radius = 200
    /// ```
    ///
    /// - Parameters:
    ///   - key: The owning entity's number, or 0 for a light no entity owns (which never reuses a slot by
    ///     key).
    ///   - time: The client time, in seconds, against which a light's ``DynamicLight/dieTime`` is judged.
    /// - Returns: The index into ``lights``.
    mutating func allocateLight(key: Int, time: Double) -> Int {
        let owned = key != 0 ? lights.firstIndex { $0.key == key } : nil
        let slot = owned ?? lights.firstIndex { Double($0.dieTime) < time } ?? 0
        lights[slot] = DynamicLight(key: key)
        return slot
    }

    /// Removes expired particles, returns what is drawn this frame, then moves every particle.
    ///
    /// The returned values are the particles as they were before the move, newest first, which is the order
    /// WinQuake's linked list draws them in.
    ///
    /// - Parameters:
    ///   - time: The client time, in seconds.
    ///   - frameTime: The seconds since the last frame.
    /// - Returns: The particles to draw this frame.
    mutating func advanceParticles(time: Double, frameTime: Float) -> [ActiveParticle] {
        particles.removeAll { Double($0.dieTime) < time }
        let drawn = Array(particles.reversed())
        for index in particles.indices {
            Self.move(&particles[index], frameTime: frameTime)
        }
        return drawn
    }

    /// Returns the lights that shine this frame, before they decay.
    ///
    /// - Parameter time: The client time, in seconds.
    /// - Returns: The lights that haven't passed their ``DynamicLight/dieTime`` and have a radius.
    func shiningLights(time: Double) -> [DynamicLight] {
        lights.filter { Double($0.dieTime) >= time && $0.radius != 0 }
    }

    /// Shrinks every live light by its decay rate (`CL_DecayLights`).
    ///
    /// A radius never goes below 0.
    ///
    /// - Parameters:
    ///   - time: The client time, in seconds.
    ///   - frameTime: The seconds since the last frame.
    mutating func decayLights(time: Double, frameTime: Float) {
        for index in lights.indices where Double(lights[index].dieTime) >= time && lights[index].radius != 0 {
            lights[index].radius = max(0, lights[index].radius - frameTime * lights[index].decay)
        }
    }

    /// Moves one particle by its velocity, then changes its velocity and colour by its behaviour.
    ///
    /// - Parameters:
    ///   - particle: The particle to move.
    ///   - frameTime: The seconds since the last frame.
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

    /// Moves a particle along a colour ramp; past its end the particle dies at the next frame.
    ///
    /// - Parameters:
    ///   - particle: The particle to recolour.
    ///   - step: How far to advance along the ramp, in ramp entries.
    ///   - ramp: The palette indices to pass through, in order.
    private static func advanceRamp(_ particle: inout ActiveParticle, by step: Float, ramp: [Int]) {
        particle.ramp += step
        if particle.ramp >= Float(ramp.count) {
            particle.dieTime = -1
        } else {
            particle.particle.color = ramp[Int(particle.ramp)]
        }
    }
}
