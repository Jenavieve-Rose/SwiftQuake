// SPDX-License-Identifier: GPL-2.0-or-later
// Alias model setup follows id Software's WinQuake r_alias.c (R_AliasCheckBBox, R_AliasSetUpTransform,
// R_AliasSetupSkin, R_AliasSetupLighting, R_AliasSetupFrame, R_AliasDrawModel) and mathlib.c
// (R_ConcatTransforms). Float expressions keep C's promotions: a `1.0` literal makes the expression double.
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// How R_AliasCheckBBox let a model through: clipped, unclipped, or unclipped and far enough to subdivide.
struct AliasAcceptance: OptionSet {
    let rawValue: Int
    static let unclipped = AliasAcceptance(rawValue: 1)
    static let distant = AliasAcceptance(rawValue: 2)
}

extension SoftwareRenderer {
    /// `ALIAS_Z_CLIP_PLANE`: vertices nearer than this are clipped.
    static let aliasNearPlane: Float = 5
    /// `LIGHT_MIN`, so no vertex needs clamping at the dark end.
    static let minimumModelLight: Int32 = 5
    /// `VID_CBITS` and `VID_GRADES`: the colormap's 64 light rows.
    static let colormapShift: Int32 = 6
    static let colormapRows: Float = 64
    /// `(float)0x8000 * 0x10000`: inverse depth fills 31 bits.
    static let inverseDepthScale: Float = 2_147_483_648

    // The 8 corners of a frame's box: 0 takes the minimum on that axis, 1 the maximum.
    private static let boxCorners: [8 of SIMD3<Int>] = [
        SIMD3(0, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 1, 1), SIMD3(0, 0, 1),
        SIMD3(1, 1, 0), SIMD3(1, 0, 0), SIMD3(1, 0, 1), SIMD3(1, 1, 1),
    ]

    /// R_AliasCheckBBox: nil when the frame's box is off screen, otherwise whether the model may skip clipping.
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

    // The eight corners in view space, noting which lie in front of the near plane and the nearest depth.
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

    // The bounding-box projection compares against the float view rectangle (`fvrectx`…).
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

    /// R_AliasSetUpTransform(0): model bytes to camera space, through the entity's axes and the view's.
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

    /// R_ConcatTransforms: `first × second` for affine 3 by 4 matrices, summed left to right.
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

    /// R_AliasTransformVector.
    @inline(__always)
    static func apply(_ transform: AffineRows, to point: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(
            point.x * transform[0].x + point.y * transform[0].y + point.z * transform[0].z + transform[0].w,
            point.x * transform[1].x + point.y * transform[1].y + point.z * transform[1].z + transform[1].w,
            point.x * transform[2].x + point.y * transform[2].y + point.z * transform[2].z + transform[2].w)
    }

    /// R_AliasDrawModel: skin, transform, lighting and frame, then the clipped or unclipped vertex path.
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
        if acceptance.contains(.unclipped) {
            drawUnclippedAlias(model, pose: pose)
        } else {
            drawClippedAlias(model, pose: pose)
        }
    }

    // R_AliasSetupLighting: ambient and shading clamped so no vertex needs clamping later.
    private func setAliasLighting(_ lighting: AliasLighting, angles: SIMD3<Float>, into setup: inout AliasDrawSetup) {
        var ambient = max(lighting.ambient, Self.minimumModelLight)
        ambient = (255 - ambient) << Self.colormapShift
        setup.ambient = max(ambient, Self.minimumModelLight)
        setup.shade = max(Float(lighting.shade), 0) * Self.colormapRows
        let axes = AngleMath.axes(of: SIMD3(-angles.x, angles.y, angles.z))
        let light = SIMD3<Float>(-1, 0, 0)
        setup.lightVector = SIMD3(
            CMath.dot(light, axes.forward), -CMath.dot(light, axes.right), CMath.dot(light, axes.up))
    }
}

/// A model's bounding box in view space for R_AliasCheckBBox: 8 corners plus up to 8 near-plane crossings.
struct AliasViewBox {
    // The 12 box edges (`aedges`).
    private static let edges: [12 of SIMD2<Int>] = [
        SIMD2(0, 1), SIMD2(1, 2), SIMD2(2, 3), SIMD2(3, 0), SIMD2(4, 5), SIMD2(5, 6), SIMD2(6, 7), SIMD2(7, 4),
        SIMD2(0, 5), SIMD2(1, 4), SIMD2(2, 7), SIMD2(3, 6),
    ]

    var points: [16 of SIMD3<Float>] = .init(repeating: .zero)
    var isNear: [16 of Bool] = .init(repeating: false)
    var count = 8
    var anyNear = false
    var allNear = true
    /// The nearest corner's depth, truncated (`minz`).
    var nearest: Int32 = 9999

    /// Adds the point where each edge with one corner in front of the near plane crosses it.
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
