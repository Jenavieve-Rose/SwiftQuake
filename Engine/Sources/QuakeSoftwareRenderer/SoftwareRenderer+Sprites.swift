// SPDX-License-Identifier: GPL-2.0-or-later
// Sprite setup follows id Software's WinQuake r_sprite.c (R_DrawSprite, R_RotateSprite, R_ClipSpriteFace,
// R_SetupAndDrawSprite, R_GetSpriteframe).
import Foundation
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// A corner of the sprite's poster: world position and texel position (`vec5_t`).
struct SpriteCorner {
    var position = SIMD3<Float>.zero
    var texel = SIMD2<Float>.zero
}

/// A projected corner (`emitpoint_t`).
struct SpriteScreenPoint {
    var u: Float = 0
    var v: Float = 0
}

/// The axes a sprite is drawn along and its frame (`spritedesc_t`).
package struct SpriteDescription: Sendable {
    package var forward = SIMD3<Float>.zero
    package var right = SIMD3<Float>.zero
    package var up = SIMD3<Float>.zero
    package var origin = SIMD3<Float>.zero
    package var modelOrigin = SIMD3<Float>.zero
}

extension SoftwareRenderer {
    /// `cos(1 degree)`: upright sprites are skipped when viewed almost straight up or down.
    static let uprightLimit = 0.999848
    /// `NEAR_CLIP`.
    static let spriteNearClip = 0.01
    /// `MAXWORKINGVERTS`: the clipped poster never has more corners.
    static let spriteCornerCapacity = 20

    /// R_DrawSprite: choose the sprite's axes from its orientation type, then clip, project and draw it.
    func drawSprite(_ sprite: SpriteModel, pose entity: EntityPose) {
        let frameNumber = sprite.frames.indices.contains(entity.frame) ? entity.frame : 0
        let frame = sprite.frames[frameNumber].element(clientTime: time, syncBase: entity.syncBase)
        guard var description = Self.spriteAxes(sprite.orientation, entity: entity, view: view) else { return }
        description.origin = entity.origin
        description.modelOrigin = view.origin - entity.origin
        if sprite.beamLength != 0 {
            let offset = description.forward * -sprite.beamLength
            description.origin += offset
            description.modelOrigin -= offset
        }
        drawSpriteFrame(frame, description: description)
    }

    /// R_DrawSprite's axes for each orientation type, or nil for an upright sprite seen from straight above or
    /// below.
    package static func spriteAxes(
        _ orientation: SpriteModel.Orientation, entity: EntityPose, view: ViewOrientation
    ) -> SpriteDescription? {
        var description = SpriteDescription()
        switch orientation {
        case .facingUpright:
            let toward = CMath.normalized(-(view.origin - entity.origin))
            guard !Self.isNearlyVertical(toward.z) else { return nil }
            description.up = SIMD3(0, 0, 1)
            description.right = CMath.normalized(SIMD3(toward.y, -toward.x, 0))
            description.forward = SIMD3(-description.right.y, description.right.x, 0)
        case .viewParallel:
            description.forward = view.forward
            description.right = view.right
            description.up = view.up
        case .viewParallelUpright:
            guard !Self.isNearlyVertical(view.forward.z) else { return nil }
            description.up = SIMD3(0, 0, 1)
            description.right = CMath.normalized(SIMD3(view.forward.y, -view.forward.x, 0))
            description.forward = SIMD3(-description.right.y, description.right.x, 0)
        case .oriented:
            let axes = AngleMath.axes(of: entity.angles)
            description.forward = axes.forward
            description.right = axes.right
            description.up = axes.up
        case .viewParallelOriented:
            let angle = Float(Double(entity.angles.z) * (Double.pi * 2 / 360))
            let sine = Float(sin(Double(angle)))
            let cosine = Float(cos(Double(angle)))
            description.forward = view.forward
            description.right = view.right * cosine + view.up * sine
            description.up = view.right * -sine + view.up * cosine
        }
        return description
    }

    private static func isNearlyVertical(_ z: Float) -> Bool {
        Double(z) > uprightLimit || Double(z) < -uprightLimit
    }

    // R_SetupAndDrawSprite: build the poster, clip it to the frustum, project it and rasterize it.
    private func drawSpriteFrame(_ frame: SpriteModel.Frame, description: SpriteDescription) {
        guard CMath.dot(description.forward, description.modelOrigin) < 0 else { return }
        let width = Float(frame.image.width)
        let height = Float(frame.image.height)
        let up = description.up * Float(frame.origin.y)
        let down = description.up * Float(frame.origin.y - frame.image.height)
        let left = description.right * Float(frame.origin.x)
        let right = description.right * Float(frame.image.width + frame.origin.x)
        let origin = description.origin
        spriteClip.corners[0][0] = SpriteCorner(position: origin + up + left, texel: SIMD2(0, 0))
        spriteClip.corners[0][1] = SpriteCorner(position: origin + up + right, texel: SIMD2(width, 0))
        spriteClip.corners[0][2] = SpriteCorner(position: origin + down + right, texel: SIMD2(width, height))
        spriteClip.corners[0][3] = SpriteCorner(position: origin + down + left, texel: SIMD2(0, height))
        var count = 4
        var current = 0
        for plane in 0..<4 {
            count = clipSpriteCorners(from: current, count: count, plane: view.clipPlanes[plane])
            current ^= 1
            if count < 3 || count >= Self.spriteCornerCapacity { return }
        }
        for index in 0..<count {
            var camera = view.transform(spriteClip.corners[current][index].position - view.origin)
            if Double(camera.z) < Self.spriteNearClip { camera.z = Float(Self.spriteNearClip) }
            let inverse = Float(1.0 / Double(camera.z))
            spriteClip.points[index] = SpriteScreenPoint(
                u: projection.xCenter + projection.xScale * inverse * camera.x,
                v: projection.yCenter - projection.yScale * inverse * camera.y)
        }
        spriteClip.points[count] = spriteClip.points[0]
        bandDraws.prepare(width: framebuffer.width, height: framebuffer.height)
        spriteRasterizer.draw(
            image: frame.image, points: spriteClip.points, count: count,
            gradients: SpriteGradients(
                description: description, view: view, projection: projection, image: frame.image),
            projection: projection, into: &bandDraws)
    }

    // R_ClipSpriteFace: keep the side of `plane` the view looks into, adding a corner where an edge crosses it.
    private func clipSpriteCorners(from input: Int, count: Int, plane: ClipPlane) -> Int {
        let output = input ^ 1
        var distances: [21 of Float] = .init(repeating: 0)
        for index in 0..<count {
            distances[index] = CMath.dot(spriteClip.corners[input][index].position, plane.normal) - plane.distance
        }
        distances[count] = distances[0]
        spriteClip.corners[input][count] = spriteClip.corners[input][0]
        var written = 0
        for index in 0..<count {
            let corner = spriteClip.corners[input][index]
            if distances[index] >= 0 {
                spriteClip.corners[output][written] = corner
                written += 1
            }
            let here = distances[index]
            let next = distances[index + 1]
            if here == 0 || next == 0 || (here > 0) == (next > 0) { continue }
            let fraction = here / (here - next)
            let following = spriteClip.corners[input][index + 1]
            spriteClip.corners[output][written] = SpriteCorner(
                position: SIMD3(
                    corner.position.x + fraction * (following.position.x - corner.position.x),
                    corner.position.y + fraction * (following.position.y - corner.position.y),
                    corner.position.z + fraction * (following.position.z - corner.position.z)),
                texel: SIMD2(
                    corner.texel.x + fraction * (following.texel.x - corner.texel.x),
                    corner.texel.y + fraction * (following.texel.y - corner.texel.y)))
            written += 1
        }
        return written
    }
}

/// The two ping-pong corner lists of the sprite clipper and the projected points (`clip_verts`, `outverts`).
struct SpriteClipBuffers {
    var corners: [2 of [21 of SpriteCorner]] = .init(repeating: .init(repeating: SpriteCorner()))
    var points: [21 of SpriteScreenPoint] = .init(repeating: SpriteScreenPoint())
}
