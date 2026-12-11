// SPDX-License-Identifier: GPL-2.0-or-later
// Hulls follow id Software's WinQuake model.c (Mod_MakeHull0, Mod_LoadClipnodes) and world.c
// (SV_InitBoxHull, SV_HullForBox, SV_HullPointContents), and vkQuake 1.37's mathlib.h
// (DoublePrecisionDotProduct) for the extended profile.
import QuakeAssets
import QuakeFoundation

/// One splitting plane of a collision hull.
struct HullPlane: Sendable {
    let normal: SIMD3<Float>
    let distance: Float
    /// The axis of an axial plane, which lets a point test read one coordinate.
    let axis: Int?
    /// Measure distances to this slanted plane in double precision, as vkQuake does (ledger L13).
    let measuresInDouble: Bool

    init(_ plane: BSPMap.Plane, measuresInDouble: Bool = false) {
        normal = plane.normal
        distance = plane.distance
        axis = plane.kind.axis
        self.measuresInDouble = measuresInDouble
    }

    init(axis: Int, distance: Float) {
        var normal = SIMD3<Float>.zero
        normal[axis] = 1
        self.normal = normal
        self.distance = distance
        self.axis = axis
        measuresInDouble = false
    }

    /// The signed distance of a point, computed as WinQuake's hull code does: one coordinate for an
    /// axial plane, otherwise a dot product in C's left-to-right order. Under the extended profile the dot
    /// product and the subtraction run in double and the result is rounded once to float.
    func signedDistance(to point: SIMD3<Float>) -> Float {
        if let axis { return point[axis] - distance }
        if measuresInDouble {
            let dot =
                Double(normal.x) * Double(point.x) + Double(normal.y) * Double(point.y)
                + Double(normal.z) * Double(point.z)
            return Float(dot - Double(distance))
        }
        return point.x * normal.x + point.y * normal.y + point.z * normal.z - distance
    }
}

/// A node of a collision hull: the front child is on the positive side of the plane.
struct HullNode: Sendable {
    let plane: HullPlane
    let front: ClipChild
    let back: ClipChild

    func child(onBackSide isBack: Bool) -> ClipChild { isBack ? back : front }
}

/// A tree of planes that says, for every point, whether a box of one size centred there fits.
///
/// Hull 0 is the map's rendering tree, where a box is a point; hulls 1 and 2 are the clip trees
/// the map compiler built for player-sized and large boxes. A box hull stands in for any entity
/// that is not a brush model.
struct ClipHull: Sendable {
    let nodes: [HullNode]
    let root: ClipChild
    /// The box this hull was built for: a trace offsets its start and end by this minimum.
    let clipMinimum: SIMD3<Float>

    /// WinQuake's `box_hull`: six axial planes around a box, empty outside and solid inside.
    static func box(minimum: SIMD3<Float>, maximum: SIMD3<Float>) -> ClipHull {
        let distances = [maximum.x, minimum.x, maximum.y, minimum.y, maximum.z, minimum.z]
        let nodes = (0..<6).map { index in
            let inner: ClipChild = index == 5 ? .contents(.solid) : .node(index + 1)
            let isMaximumPlane = index & 1 == 0
            return HullNode(
                plane: HullPlane(axis: index >> 1, distance: distances[index]),
                front: isMaximumPlane ? .contents(.empty) : inner,
                back: isMaximumPlane ? inner : .contents(.empty))
        }
        return ClipHull(nodes: nodes, root: .node(0), clipMinimum: .zero)
    }

    /// `SV_HullPointContents`: what fills `point`, starting the walk at `start`.
    func contents(at point: SIMD3<Float>, from start: ClipChild) -> BSPContents {
        var child = start
        while true {
            switch child {
            case .contents(let contents):
                return contents
            case .node(let index):
                let node = nodes[index]
                child = node.child(onBackSide: node.plane.signedDistance(to: point) < 0)
            }
        }
    }

    func contents(at point: SIMD3<Float>) -> BSPContents { contents(at: point, from: root) }
}

/// The three hulls of every brush submodel of a map, sharing one copy of each tree.
struct MapHulls: Sendable {
    /// `clip_mins` of hulls 1 and 2 (model.c, Mod_LoadClipnodes).
    static let playerClipMinimum = SIMD3<Float>(-16, -16, -24)
    static let largeClipMinimum = SIMD3<Float>(-32, -32, -24)

    private let pointNodes: [HullNode]
    private let clipNodes: [HullNode]
    private let roots: [(point: ClipChild, player: ClipChild, large: ClipChild)]

    init(_ map: BSPMap, profile: EngineProfile = .classic) {
        let double = profile.follows(.doublePrecisionPlanes)
        func clipChild(_ child: BSPChild) -> ClipChild {
            switch child {
            case .node(let index): .node(index)
            case .leaf(let index): .contents(map.leaves[index].contents)
            }
        }
        pointNodes = map.nodes.map { node in
            HullNode(
                plane: HullPlane(map.planes[node.planeIndex], measuresInDouble: double), front: clipChild(node.front),
                back: clipChild(node.back))
        }
        clipNodes = map.clipNodes.map { node in
            HullNode(
                plane: HullPlane(map.planes[node.planeIndex], measuresInDouble: double), front: node.front,
                back: node.back)
        }
        roots = map.submodels.map { submodel in
            (clipChild(submodel.pointHullRoot), submodel.clipHullRoots[0], submodel.clipHullRoots[1])
        }
    }

    var submodelCount: Int { roots.count }

    /// The hull of one submodel for a box of `size`: a point under 3 units wide, the player hull up
    /// to 32, otherwise the large hull (`SV_HullForEntity`).
    func hull(ofSubmodel index: Int, forBoxSize size: SIMD3<Float>) -> ClipHull {
        let roots = roots[index]
        if size.x < 3 { return ClipHull(nodes: pointNodes, root: roots.point, clipMinimum: .zero) }
        if size.x <= 32 { return ClipHull(nodes: clipNodes, root: roots.player, clipMinimum: Self.playerClipMinimum) }
        return ClipHull(nodes: clipNodes, root: roots.large, clipMinimum: Self.largeClipMinimum)
    }

    /// The world's point hull, for `SV_PointContents`.
    var worldPointHull: ClipHull { ClipHull(nodes: pointNodes, root: roots[0].point, clipMinimum: .zero) }
}
