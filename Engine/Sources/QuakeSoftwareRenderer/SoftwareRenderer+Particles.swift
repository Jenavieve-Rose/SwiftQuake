// SPDX-License-Identifier: GPL-2.0-or-later
// Particle drawing follows id Software's WinQuake r_part.c (R_DrawParticles: the shrunk projection axes) and
// d_part.c (D_DrawParticle, the portable C version): a square whose size grows with nearness, depth tested.
import QuakeClient
import QuakeFoundation

extension SoftwareRenderer {
    /// The depth in front of the view, in world units, below which a particle isn't drawn (`PARTICLE_Z_CLIP`).
    static let particleNearClip: Float = 8

    /// Draws every particle, in the order the client keeps them.
    ///
    /// This is `R_DrawParticles` (`r_part.c`). Each particle's square is recorded first, then the row
    /// bands draw the recorded squares (see `BandDrawRecorder.swift`), depth tested.
    ///
    /// ```swift
    /// drawParticles(frame.particles)
    /// ```
    ///
    /// - Parameter particles: The frame's particles, from the client.
    func drawParticles(_ particles: [Particle]) {
        bandDraws.prepare(width: framebuffer.width, height: framebuffer.height)
        let right = view.right * projection.xScaleShrink
        let up = view.up * projection.yScaleShrink
        // By index: an iterator over the array allocates per element in unoptimised builds.
        for index in particles.indices {
            drawParticle(particles[index], right: right, up: up)
        }
        drawRecordedRows()
    }

    /// Records the square one particle covers, if it is in front of the view and inside the screen.
    ///
    /// This is `D_DrawParticle` (`d_part.c`, the portable C version). The particle is projected to the
    /// screen; its square's size in pixels grows as inverse depth does, and is limited to
    /// ``ViewProjection/particleMinimumSize`` and ``ViewProjection/particleMaximumSize``. A particle
    /// whose origin is outside the view rectangle, or nearer than ``particleNearClip``, records nothing.
    ///
    /// - Parameters:
    ///   - particle: The particle to draw.
    ///   - right: The view's right axis scaled by the projection's shrink, from ``drawParticles(_:)``.
    ///   - up: The view's up axis scaled by the projection's shrink, from ``drawParticles(_:)``.
    private func drawParticle(_ particle: Particle, right: SIMD3<Float>, up: SIMD3<Float>) {
        let local = particle.origin - view.origin
        let x = CMath.dot(local, right)
        let y = CMath.dot(local, up)
        let z = CMath.dot(local, view.forward)
        guard z >= Self.particleNearClip else { return }
        let inverse = Float(1.0 / Double(z))
        let u = Int(Int32(saturating: Double(projection.xCenter + inverse * x) + 0.5))
        let v = Int(Int32(saturating: Double(projection.yCenter - inverse * y) + 0.5))
        let rect = projection.rect
        guard v <= projection.particleBottom, u <= projection.particleRight, v >= rect.y, u >= rect.x else { return }
        let depth = Int32(saturating: inverse * 0x8000)
        let size = Int(
            (depth >> projection.particleSizeShift).clamped(
                low: projection.particleMinimumSize, high: projection.particleMaximumSize))
        bandDraws.drawParticle(
            column: u, row: v, size: size, depth: depth, color: UInt8(truncatingIfNeeded: particle.color))
    }
}
