// SPDX-License-Identifier: GPL-2.0-or-later
// Sprite setup follows id Software's WinQuake r_sprite.c (R_DrawSprite, R_RotateSprite, R_ClipSpriteFace,
// R_SetupAndDrawSprite, R_GetSpriteframe).
import Foundation
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// A corner of the sprite's poster: world position and texel position (`vec5_t`).
///
/// A sprite is drawn as a flat rectangle, a poster, that starts with four corners. Clipping the poster to
/// the view frustum can add more corners, and each new corner's position and texel are interpolated
/// along the edge it lies on.
///
/// ```swift
/// let corner = SpriteCorner(position: origin + up + left, texel: SIMD2(0, 0))
/// ```
struct SpriteCorner {
    /// The corner's position in the world, in world units.
    var position = SIMD3<Float>.zero

    /// The corner's position on the sprite's image, in texels: `x` across from the left, `y` down from the top.
    var texel = SIMD2<Float>.zero
}

/// A projected corner of the sprite's poster (`emitpoint_t`).
///
/// The corners that survive clipping are projected to the screen, and the sprite rasterizer walks the
/// edges between them to find the rows and columns the sprite covers.
///
/// ```swift
/// let point = SpriteScreenPoint(
///     u: projection.xCenter + projection.xScale * inverse * camera.x,
///     v: projection.yCenter - projection.yScale * inverse * camera.y)
/// ```
struct SpriteScreenPoint {
    /// The corner's screen column, in pixels, with fractions.
    var u: Float = 0

    /// The corner's screen row, in pixels, with fractions.
    var v: Float = 0
}

/// The axes a sprite is drawn along, and where it is (`spritedesc_t`).
///
/// ``SoftwareRenderer/spriteAxes(_:entity:view:)`` fills in the three axes from the sprite's
/// orientation type, and ``SoftwareRenderer/drawSprite(_:pose:)`` fills in the positions. The rest of the
/// sprite setup and the rasterizer read it.
///
/// ```swift
/// guard var description = SoftwareRenderer.spriteAxes(sprite.orientation, entity: entity, view: view)
/// else { return }
/// description.origin = entity.origin
/// ```
package struct SpriteDescription: Sendable {
    /// The poster's normal, as a unit vector in world space (`vpn`).
    ///
    /// It points the way the viewer looks at the poster: into the screen, away from the viewer.
    package var forward = SIMD3<Float>.zero

    /// The direction of the sprite image's horizontal axis, as a unit vector in world space.
    package var right = SIMD3<Float>.zero

    /// The direction of the sprite image's vertical axis, as a unit vector in world space.
    package var up = SIMD3<Float>.zero

    /// The sprite's position in the world, in world units, after any beam length is applied.
    package var origin = SIMD3<Float>.zero

    /// The vector from the sprite's ``origin`` to the viewer, in world units (`modelorg`).
    ///
    /// A sprite whose ``forward`` has a non-negative dot product with this vector is seen from behind and
    /// isn't drawn.
    package var modelOrigin = SIMD3<Float>.zero
}

extension SoftwareRenderer {
    /// `cos(1 degree)`: upright sprites are skipped when viewed almost straight up or down.
    static let uprightLimit = 0.999848
    /// `NEAR_CLIP`.
    static let spriteNearClip = 0.01
    /// `MAXWORKINGVERTS`: the clipped poster never has more corners.
    static let spriteCornerCapacity = 20

    /// Draws one sprite entity: chooses its axes from its orientation type, then clips, projects and draws it.
    ///
    /// This is `R_DrawSprite` (`r_sprite.c`). The frame shown is the entity's frame, or frame 0 when that
    /// is out of range; a frame group picks its image from the client's time. A sprite with a beam length
    /// is moved back along its ``SpriteDescription/forward`` axis by that length. Nothing is drawn for an
    /// upright sprite seen from straight above or below, or for one seen from behind.
    ///
    /// ```swift
    /// drawSprite(sprite, pose: entity)
    /// ```
    ///
    /// - Parameters:
    ///   - sprite: The sprite model to draw.
    ///   - entity: The entity's pose: its origin, angles, frame and sync base.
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

    /// Returns the axes a sprite is drawn along for its orientation type.
    ///
    /// These are the axes `R_DrawSprite` (`r_sprite.c`) chooses. The result's `origin` and `modelOrigin`
    /// are left at zero for the caller to fill in. An upright sprite (`.facingUpright` or
    /// `.viewParallelUpright`) has no axes when the direction it follows is almost straight up or
    /// down, within 1 degree.
    ///
    /// ```swift
    /// let description = SoftwareRenderer.spriteAxes(.viewParallel, entity: entity, view: view)
    /// ```
    ///
    /// - Parameters:
    ///   - orientation: The sprite's orientation type, from its file's header.
    ///   - entity: The sprite entity; its position and, for the oriented types, its angles are used.
    ///   - view: The camera axes and position.
    /// - Returns: The sprite's axes, or `nil` for an upright sprite seen from straight above or below.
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

    /// Returns `true` if a direction's vertical component is within 1 degree of straight up or down;
    /// otherwise, `false`.
    ///
    /// - Parameter z: The `z` component of a unit direction.
    /// - Returns: Whether `z` is beyond `uprightLimit` in either direction.
    private static func isNearlyVertical(_ z: Float) -> Bool {
        Double(z) > uprightLimit || Double(z) < -uprightLimit
    }

    /// Builds the sprite's poster, clips it to the frustum, projects it and rasterizes it.
    ///
    /// This is `R_SetupAndDrawSprite` (`r_sprite.c`). The poster's four corners lie in the plane of the
    /// description's `right` and `up` axes, placed so the frame's origin lands on the description's
    /// origin. Nothing is drawn if the sprite is seen from behind, or if clipping leaves fewer than three
    /// corners.
    ///
    /// - Parameters:
    ///   - frame: The image to draw and where it sits relative to the sprite's origin.
    ///   - description: The sprite's axes and position.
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

    /// Clips the poster's corners against one frustum plane, returning how many corners result.
    ///
    /// This is `R_ClipSpriteFace` (`r_sprite.c`). It keeps the corners on the side of `plane` the view looks
    /// into, adding a corner where an edge crosses the plane. The input list is read from
    /// `spriteClip.corners[input]` and the result is written to the other list, so calls alternate.
    ///
    /// - Parameters:
    ///   - input: The index, 0 or 1, of the list of corners to clip.
    ///   - count: The number of corners in that list.
    ///   - plane: The frustum plane to clip against.
    /// - Returns: The number of corners written to the other list.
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
///
/// The renderer keeps one of these and reuses it for every sprite, so drawing a sprite allocates nothing.
/// Each clip pass reads one corner list and writes the other, then the corners left after the last pass
/// are projected into ``points``. Every list has one spare element, so a list can repeat its first corner
/// at the end to avoid wrapping.
///
/// ```swift
/// spriteClip.corners[0][0] = SpriteCorner(position: origin + up + left, texel: SIMD2(0, 0))
/// ```
struct SpriteClipBuffers {
    /// The two lists of corners the clip passes alternate between, each with room for the clipped poster's
    /// corners and one repeat of the first.
    var corners: [2 of [21 of SpriteCorner]] = .init(repeating: .init(repeating: SpriteCorner()))

    /// The projected corners of the clipped poster, with the first repeated after the last.
    var points: [21 of SpriteScreenPoint] = .init(repeating: SpriteScreenPoint())
}
