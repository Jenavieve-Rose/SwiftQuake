// SPDX-License-Identifier: GPL-2.0-or-later
// Particle drawing follows id Software's WinQuake r_part.c (R_DrawParticles: the shrunk projection axes) and
// d_part.c (D_DrawParticle, the portable C version): a square whose size grows with nearness, depth tested.
import QuakeClient
import QuakeFoundation

extension SoftwareRenderer {
    /// `PARTICLE_Z_CLIP`: particles nearer than this are skipped.
    static let particleNearClip: Float = 8

    /// R_DrawParticles: every particle, in the order the client keeps them.
    func drawParticles(_ particles: [Particle]) {
        let right = view.right * projection.xScaleShrink
        let up = view.up * projection.yScaleShrink
        // By index: an iterator over the array allocates per element in unoptimised builds.
        for index in particles.indices {
            drawParticle(particles[index], right: right, up: up)
        }
    }

    // D_DrawParticle.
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
        let color = UInt8(truncatingIfNeeded: particle.color)
        for row in 0..<size {
            let start = (v + row) * framebuffer.width + u
            for offset in start..<(start + size) where Int32(framebuffer.depth[offset]) <= depth {
                framebuffer.depth[offset] = Int16(truncatingIfNeeded: depth)
                framebuffer.pixels[offset] = color
            }
        }
    }
}
