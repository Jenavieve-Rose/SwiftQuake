// SPDX-License-Identifier: GPL-2.0-or-later
// Alias model setup follows id Software's WinQuake r_alias.c (R_AliasCheckBBox, R_AliasSetUpTransform,
// R_AliasSetupSkin, R_AliasSetupLighting, R_AliasSetupFrame, R_AliasDrawModel) and mathlib.c
// (R_ConcatTransforms). Float expressions keep C's promotions: a `1.0` literal makes the expression double.
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// How R_AliasCheckBBox let a model through: clipped, unclipped, or unclipped and far enough to subdivide.
///
/// ``SoftwareRenderer/aliasAcceptance(_:pose:)`` returns `nil` for a model that is off screen, the empty set
/// for one that crosses an edge of the view or the near plane and needs clipping, and otherwise one of the
/// two sets below. ``SoftwareRenderer/drawAliasModel(_:pose:lighting:acceptance:isViewModel:)`` picks its
/// vertex path from the result.
///
/// ```swift
/// if let acceptance = aliasAcceptance(model, pose: entity) {
///     drawAliasModel(model, pose: entity, lighting: lighting, acceptance: acceptance, isViewModel: false)
/// }
/// ```
struct AliasAcceptance: OptionSet {
    /// The flags as the number the set is stored in.
    let rawValue: Int

    /// The model is wholly inside the view and in front of the near plane, so it needs no clipping.
    static let unclipped = AliasAcceptance(rawValue: 1)

    /// The model is also far enough away that its triangles are subdivided.
    ///
    /// This is set only together with ``unclipped``.
    static let distant = AliasAcceptance(rawValue: 2)
}

extension SoftwareRenderer {
    /// `ALIAS_Z_CLIP_PLANE`: vertices nearer than this are clipped.
    static let aliasNearPlane: Float = 5
    /// `(float)0x8000 * 0x10000`: inverse depth fills 31 bits.
    static let inverseDepthScale: Float = 2_147_483_648

    /// The 8 corners of a frame's box: 0 takes the minimum on that axis, 1 the maximum.
    private static let boxCorners: [8 of SIMD3<Int>] = [
        SIMD3(0, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 1, 1), SIMD3(0, 0, 1),
        SIMD3(1, 1, 0), SIMD3(1, 0, 0), SIMD3(1, 0, 1), SIMD3(1, 1, 1),
    ]

    /// Returns whether an alias model is on screen and whether it may skip clipping, as R_AliasCheckBBox does.
    ///
    /// The frame's bounding box is moved into view space and projected. The model is rejected when every
    /// corner is behind the near plane or every corner is beyond the same edge of the view. It may skip
    /// clipping only when no corner is near the near plane and none is outside the view. It is also marked
    /// distant when its nearest point is past the transition distance, adjusted for the model's average
    /// triangle size.
    ///
    /// ```swift
    /// guard let acceptance = aliasAcceptance(model, pose: entity) else { return }
    /// ```
    ///
    /// - Parameters:
    ///   - model: The alias model to test.
    ///   - entity: The entity's origin, angles and frame. A frame number outside the model uses frame 0.
    /// - Returns: `nil` when the box is off screen; the empty set when the model needs clipping; otherwise
    ///   ``AliasAcceptance/unclipped``, with ``AliasAcceptance/distant`` added for a far model.
    func aliasAcceptance(_ model: AliasModel, pose entity: EntityPose) -> AliasAcceptance? {
        let transform = aliasTransform(model, origin: entity.origin, angles: entity.angles)
        let frame = model.frames.indices.contains(entity.frame) ? model.frames[entity.frame] : model.frames[0]
        var box = Self.viewBox(
            minimum: SIMD3<Float>(frame.boundsMinimum.position), maximum: SIMD3<Float>(frame.boundsMaximum.position),
            transform: transform)
        if box.allNear { return nil }
        if box.anyNear { box.addNearPlaneCrossings() }
        var anyClip: AliasClipFlags = []
        var allClip = AliasClipFlags.screenSides
        for index in 0..<box.count where !box.isNear[index] {
            let flags = boxClipFlags(box.points[index])
            anyClip.formUnion(flags)
            allClip.formIntersection(flags)
        }
        if !allClip.isEmpty { return nil }
        guard anyClip.isEmpty, !box.anyNear else { return [] }
        let size = Float(Double(model.averageTriangleSize) * (1.0 / 11.0))
        if Float(box.nearest) > projection.aliasTransition + size * projection.aliasResolutionFudge {
            return [.unclipped, .distant]
        }
        return .unclipped
    }

    /// Returns the eight corners of a box in view space.
    ///
    /// The result notes which corners are nearer than ``aliasNearPlane`` and the nearest depth of the rest.
    ///
    /// - Parameters:
    ///   - minimum: The box's smallest corner, in the model's coordinates.
    ///   - maximum: The box's largest corner, in the model's coordinates.
    ///   - transform: The model-to-view transform from ``aliasTransform(_:origin:angles:)``.
    /// - Returns: The box's corners with their near-plane flags.
    private static func viewBox(minimum: SIMD3<Float>, maximum: SIMD3<Float>, transform: AffineRows) -> AliasViewBox {
        var box = AliasViewBox()
        for corner in 0..<8 {
            let choice = boxCorners[corner]
            let base = SIMD3<Float>(
                choice.x != 0 ? maximum.x : minimum.x, choice.y != 0 ? maximum.y : minimum.y,
                choice.z != 0 ? maximum.z : minimum.z)
            box.points[corner] = apply(transform, to: base)
            if box.points[corner].z < aliasNearPlane {
                box.isNear[corner] = true
                box.anyNear = true
            } else {
                if box.points[corner].z < Float(box.nearest) { box.nearest = Int32(saturating: box.points[corner].z) }
                box.allNear = false
            }
        }
        return box
    }

    /// Returns which edges of the view a view-space point projects outside.
    ///
    /// The point is projected and compared against the float view rectangle (`fvrectx`…).
    ///
    /// - Parameter point: A point in view space, in front of the near plane.
    /// - Returns: The sides of the view rectangle the projected point lies beyond.
    private func boxClipFlags(_ point: SIMD3<Float>) -> AliasClipFlags {
        let inverse = Float(1.0 / Double(point.z))
        let x = point.x * projection.xScale * inverse + projection.xCenter
        let y = point.y * projection.yScale * inverse + projection.yCenter
        var flags: AliasClipFlags = []
        if x < Float(projection.rect.x) { flags.insert(.left) }
        if y < Float(projection.rect.y) { flags.insert(.top) }
        if x > Float(projection.rect.right) { flags.insert(.right) }
        if y > Float(projection.rect.bottom) { flags.insert(.bottom) }
        return flags
    }

    /// Returns the transform from a model's stored coordinates to camera space, as R_AliasSetUpTransform(0) does.
    ///
    /// It scales and offsets the model's byte coordinates by the model's own scale and origin, rotates them
    /// by the entity's axes and moves them by the entity's offset from the camera, then rotates into the
    /// view's axes.
    ///
    /// - Parameters:
    ///   - model: The alias model, whose `scale` and `origin` map its stored coordinates.
    ///   - origin: The entity's position in the world.
    ///   - angles: The entity's pitch, yaw and roll, in degrees.
    /// - Returns: The affine transform, as three rows of a 3 by 4 matrix.
    func aliasTransform(_ model: AliasModel, origin: SIMD3<Float>, angles: SIMD3<Float>) -> AffineRows {
        let axes = AngleMath.axes(of: SIMD3(-angles.x, angles.y, angles.z))
        let scaling: AffineRows = [
            SIMD4(model.scale.x, 0, 0, model.origin.x), SIMD4(0, model.scale.y, 0, model.origin.y),
            SIMD4(0, 0, model.scale.z, model.origin.z),
        ]
        let modelOrigin = view.origin - origin
        var rotation: AffineRows = .init(repeating: .zero)
        for row in 0..<3 {
            rotation[row] = SIMD4(axes.forward[row], -axes.right[row], axes.up[row], -modelOrigin[row])
        }
        let viewRows: AffineRows = [
            SIMD4(view.right, 0), SIMD4(-view.up, 0), SIMD4(view.forward, 0),
        ]
        return Self.concatenate(viewRows, Self.concatenate(rotation, scaling))
    }

    /// Returns `first × second` for affine 3 by 4 matrices, summed left to right, as R_ConcatTransforms does.
    ///
    /// The product applies `second` first, then `first`.
    ///
    /// - Parameters:
    ///   - first: The transform applied last.
    ///   - second: The transform applied first.
    /// - Returns: The combined transform.
    static func concatenate(_ first: AffineRows, _ second: AffineRows) -> AffineRows {
        var result: AffineRows = .init(repeating: .zero)
        for row in 0..<3 {
            let a = first[row]
            for column in 0..<3 {
                result[row][column] = a.x * second[0][column] + a.y * second[1][column] + a.z * second[2][column]
            }
            result[row].w = a.x * second[0].w + a.y * second[1].w + a.z * second[2].w + a.w
        }
        return result
    }

    /// Returns `point` moved by an affine transform, as R_AliasTransformVector does.
    ///
    /// - Parameters:
    ///   - transform: The transform, as three rows of a 3 by 4 matrix.
    ///   - point: The point to move.
    /// - Returns: The transformed point.
    @inline(__always)
    static func apply(_ transform: AffineRows, to point: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(
            point.x * transform[0].x + point.y * transform[0].y + point.z * transform[0].z + transform[0].w,
            point.x * transform[1].x + point.y * transform[1].y + point.z * transform[1].z + transform[1].w,
            point.x * transform[2].x + point.y * transform[2].y + point.z * transform[2].z + transform[2].w)
    }

    /// Draws an alias model, as R_AliasDrawModel does.
    ///
    /// It picks the skin and the frame's pose for the client time, sets up the transform and lighting, and
    /// then takes the unclipped vertex path when `acceptance` contains ``AliasAcceptance/unclipped`` and the
    /// clipped one otherwise. An unclipped model's transform also folds in the projection's scales so that
    /// vertices come out in screen units. A skin or frame number outside the model uses the first.
    ///
    /// ```swift
    /// drawAliasModel(model, pose: entity, lighting: lighting, acceptance: acceptance, isViewModel: false)
    /// ```
    ///
    /// - Parameters:
    ///   - model: The alias model to draw.
    ///   - entity: The entity's origin, angles, skin, frame and animation sync.
    ///   - lighting: The light at the entity's position, from which ambient and shade are set.
    ///   - acceptance: The result of ``aliasAcceptance(_:pose:)`` for this model, which must not be `nil`.
    ///   - isViewModel: Whether this is the player's weapon model, which uses a larger inverse-depth scale.
    func drawAliasModel(
        _ model: AliasModel, pose entity: EntityPose, lighting: AliasLighting, acceptance: AliasAcceptance,
        isViewModel: Bool
    ) {
        var setup = AliasDrawSetup()
        let skinNumber = model.skins.indices.contains(entity.skin) ? entity.skin : 0
        setup.skin = model.skins[skinNumber].element(clientTime: time, syncBase: entity.syncBase)
        setup.skinWidth = Int32(model.skinWidth)
        setup.seamAdjust = (Int32(model.skinWidth) >> 1) << 16
        setup.colormap = colormap(forEntity: entity, isViewModel: isViewModel)
        setup.transform = aliasTransform(model, origin: entity.origin, angles: entity.angles)
        if acceptance.contains(.unclipped) {
            let factor = 1.0 / Double(Self.inverseDepthScale)
            for column in 0..<4 {
                setup.transform[0][column] = Float(
                    Double(setup.transform[0][column]) * (Double(projection.xScale) * factor))
                setup.transform[1][column] = Float(
                    Double(setup.transform[1][column]) * (Double(projection.yScale) * factor))
                setup.transform[2][column] = Float(Double(setup.transform[2][column]) * factor)
            }
        }
        setAliasLighting(lighting, angles: entity.angles, into: &setup)
        setup.subdivides = acceptance == [.unclipped, .distant]
        setup.inverseDepthScale = isViewModel ? Float(Double(Self.inverseDepthScale) * 3.0) : Self.inverseDepthScale
        let frame = model.frames.indices.contains(entity.frame) ? model.frames[entity.frame] : model.frames[0]
        let pose = frame.poses.element(clientTime: time, syncBase: entity.syncBase)
        aliasState.setup = setup
        bandDraws.prepare(width: framebuffer.width, height: framebuffer.height)
        bandDraws.begin(setup)
        if acceptance.contains(.unclipped) {
            drawUnclippedAlias(model, pose: pose)
        } else {
            drawClippedAlias(model, pose: pose)
        }
    }

    /// Sets the draw's ambient light, shade and light direction, as R_AliasSetupLighting does.
    ///
    /// The work is done by the shading both renderers share.
    ///
    /// - Parameters:
    ///   - lighting: The light at the entity's position.
    ///   - angles: The entity's pitch, yaw and roll, in degrees.
    ///   - setup: The draw's setup, whose lighting fields are filled in.
    private func setAliasLighting(_ lighting: AliasLighting, angles: SIMD3<Float>, into setup: inout AliasDrawSetup) {
        let shading = AliasVertexShading(lighting: lighting, angles: angles)
        setup.ambient = shading.ambient
        setup.shade = shading.shade
        setup.lightVector = shading.lightVector
    }
}

/// A model's bounding box in view space for R_AliasCheckBBox: 8 corners plus up to 8 near-plane crossings.
///
/// `aliasAcceptance(_:pose:)` fills one in with the box's eight corners, then calls
/// ``addNearPlaneCrossings()`` when some corners are nearer than the near plane, so that the part of the box
/// that is in front of the plane can be projected. Only the first ``count`` entries of ``points`` and
/// ``isNear`` are meaningful.
///
/// ```swift
/// var box = Self.viewBox(minimum: low, maximum: high, transform: transform)
/// if box.anyNear { box.addNearPlaneCrossings() }
/// ```
struct AliasViewBox {
    /// The 12 box edges (`aedges`), each as the indices of its two corners.
    private static let edges: [12 of SIMD2<Int>] = [
        SIMD2(0, 1), SIMD2(1, 2), SIMD2(2, 3), SIMD2(3, 0), SIMD2(4, 5), SIMD2(5, 6), SIMD2(6, 7), SIMD2(7, 4),
        SIMD2(0, 5), SIMD2(1, 4), SIMD2(2, 7), SIMD2(3, 6),
    ]

    /// The corners in view space: the box's eight, then each near-plane crossing that was added.
    var points: [16 of SIMD3<Float>] = .init(repeating: .zero)

    /// Whether each point in ``points`` is nearer than the near plane; always `false` for a crossing.
    var isNear: [16 of Bool] = .init(repeating: false)

    /// How many entries of ``points`` are in use: 8, plus one for each crossing.
    var count = 8

    /// A Boolean value that indicates whether any corner is nearer than the near plane.
    var anyNear = false

    /// A Boolean value that indicates whether every corner is nearer than the near plane.
    var allNear = true
    /// The nearest corner's depth, truncated (`minz`).
    var nearest: Int32 = 9999

    /// Adds the point where each edge with one corner in front of the near plane crosses it.
    ///
    /// Each crossing is appended to ``points`` with its depth set to the near plane, and ``count`` grows by
    /// one for it.
    mutating func addNearPlaneCrossings() {
        let plane = SoftwareRenderer.aliasNearPlane
        for edge in 0..<12 {
            let first = Self.edges[edge].x
            let second = Self.edges[edge].y
            guard isNear[first] != isNear[second] else { continue }
            let from = points[first]
            let to = points[second]
            let fraction = (plane - from.z) / (to.z - from.z)
            points[count] = SIMD3(from.x + (to.x - from.x) * fraction, from.y + (to.y - from.y) * fraction, plane)
            isNear[count] = false
            count += 1
        }
    }
}
