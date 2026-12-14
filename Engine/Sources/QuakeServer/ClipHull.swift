// SPDX-License-Identifier: GPL-2.0-or-later
// Hulls follow id Software's WinQuake model.c (Mod_MakeHull0, Mod_LoadClipnodes) and world.c
// (SV_InitBoxHull, SV_HullForBox, SV_HullPointContents), and vkQuake 1.37's mathlib.h
// (DoublePrecisionDotProduct) for the extended profile.
import QuakeAssets
import QuakeFoundation

/// One splitting plane of a collision hull.
///
/// A hull node tests which side of its plane a point is on. Planes taken from the map keep the map's normal
/// and distance; the six planes of a box hull are always axial. A point is in front of the plane when its
/// ``signedDistance(to:)`` is zero or more. The precision of that distance depends on the level's profile for
/// a slanted plane (see ``measuresInDouble``) and is the same under both for an axial one.
///
/// ```swift
/// let plane = HullPlane(axis: 2, distance: 64)
/// let height = plane.signedDistance(to: SIMD3(10, 20, 100))  // 36
/// ```
struct HullPlane: Sendable {
    /// The plane's unit normal, which points toward its front side.
    let normal: SIMD3<Float>

    /// The plane's distance from the origin along ``normal``, in world units.
    let distance: Float

    /// The axis of an axial plane, which lets a point test read one coordinate.
    ///
    /// 0, 1 or 2 for a plane that faces along x, y or z; `nil` for any other plane.
    let axis: Int?

    /// A Boolean value that indicates whether distances to this plane are measured in double precision.
    ///
    /// vkQuake measures this way (`DoublePrecisionDotProduct` in `mathlib.h`) and WinQuake doesn't (ledger
    /// L13), so it is `true` for the map's planes under the extended profile. It has no effect on an axial
    /// plane, whose distance is one subtraction.
    let measuresInDouble: Bool

    /// Creates a plane from one of the map's planes.
    ///
    /// - Parameters:
    ///   - plane: The map plane whose normal, distance and axis are copied.
    ///   - measuresInDouble: Whether to measure distances to a slanted plane in double precision, as vkQuake
    ///     does. The default measures them in single precision, as WinQuake does.
    init(_ plane: BSPMap.Plane, measuresInDouble: Bool = false) {
        normal = plane.normal
        distance = plane.distance
        axis = plane.kind.axis
        self.measuresInDouble = measuresInDouble
    }

    /// Creates an axial plane that faces along the positive direction of `axis`.
    ///
    /// - Parameters:
    ///   - axis: The coordinate the plane is perpendicular to: 0 for x, 1 for y, 2 for z.
    ///   - distance: The plane's coordinate along `axis`, in world units.
    init(axis: Int, distance: Float) {
        var normal = SIMD3<Float>.zero
        normal[axis] = 1
        self.normal = normal
        self.distance = distance
        self.axis = axis
        measuresInDouble = false
    }

    /// Returns the signed distance of `point` from the plane.
    ///
    /// The distance is computed as WinQuake's hull code does: one coordinate for an axial plane, otherwise
    /// a dot product in C's left-to-right order, so the rounding matches the original. When
    /// ``measuresInDouble`` is `true`, as under the extended profile, the dot product and the subtraction run
    /// in double precision and the result is rounded once to `Float`, as vkQuake does. The distance is
    /// positive in front of the plane and negative behind it.
    ///
    /// - Parameter point: The point to test, in the hull's own coordinates.
    /// - Returns: The distance in world units; zero for a point on the plane.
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
///
/// A node is either a branch to another node or a leaf that names what fills the region, as a ``ClipChild``.
/// The nodes of a hull are kept in an array and refer to each other by index.
///
/// ```swift
/// let node = hull.nodes[index]
/// let next = node.child(onBackSide: node.plane.signedDistance(to: point) < 0)
/// ```
struct HullNode: Sendable {
    /// The plane that splits the node's region in two.
    let plane: HullPlane

    /// What lies in front of ``plane``: another node, or the contents of a region.
    let front: ClipChild

    /// What lies behind ``plane``: another node, or the contents of a region.
    let back: ClipChild

    /// Returns the child on the chosen side of the plane.
    ///
    /// - Parameter isBack: `true` for the side behind the plane; `false` for the side in front.
    /// - Returns: ``back`` when `isBack` is `true`; otherwise, ``front``.
    func child(onBackSide isBack: Bool) -> ClipChild { isBack ? back : front }
}

/// A tree of planes that says, for every point, whether a box of one size centred there fits.
///
/// Hull 0 is the map's rendering tree, where a box is a point; hulls 1 and 2 are the clip trees
/// the map compiler built for player-sized and large boxes. A box hull stands in for any entity
/// that is not a brush model.
///
/// ``MapHulls`` makes the hulls of a map's brush models and ``box(minimum:maximum:)`` makes the hull of any
/// other entity. A hull has no state of its own beyond its nodes, so ``contents(at:)`` and the two traces only
/// read it: ``trace(from:to:)`` for the classic profile (`HullTrace.swift`) and ``iterativeTrace(from:to:)``
/// for the extended one (`IterativeHullTrace.swift`).
///
/// ```swift
/// let hull = ClipHull.box(minimum: SIMD3(-8, -8, -8), maximum: SIMD3(8, 8, 8))
/// let inside = hull.contents(at: .zero)  // .solid
/// ```
struct ClipHull: Sendable {
    /// The hull's nodes, which ``HullNode/front`` and ``HullNode/back`` name by index.
    let nodes: [HullNode]

    /// Where a walk of the hull starts: a node, or the contents of a hull with no planes.
    let root: ClipChild

    /// The box this hull was built for: a trace offsets its start and end by this minimum.
    let clipMinimum: SIMD3<Float>

    /// Returns a hull of six axial planes around a box, empty outside and solid inside.
    ///
    /// This is WinQuake's `box_hull` (`SV_InitBoxHull`, `SV_HullForBox`). The hull's ``clipMinimum`` is zero,
    /// because the box has already been grown by the size of the box that will be traced against it.
    ///
    /// - Parameters:
    ///   - minimum: The box's lowest corner, in world units.
    ///   - maximum: The box's highest corner, in world units.
    /// - Returns: The hull, whose root is the first of its six nodes.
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

    /// Returns what fills `point`, walking the hull from `start`.
    ///
    /// This is `SV_HullPointContents`. The walk goes to the front or back child at each node until it
    /// reaches a leaf.
    ///
    /// - Parameters:
    ///   - point: The point to look up, in the hull's own coordinates.
    ///   - start: The node or leaf to begin at, such as ``root``, or the far side of a split during a trace.
    /// - Returns: The contents of the leaf the walk ends in.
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

    /// Returns what fills `point`, walking the hull from its root.
    ///
    /// - Parameter point: The point to look up, in the hull's own coordinates.
    /// - Returns: The contents of the leaf the walk ends in.
    func contents(at point: SIMD3<Float>) -> BSPContents { contents(at: point, from: root) }
}

/// The three hulls of every brush submodel of a map, sharing one copy of each tree.
///
/// The point hull is the map's rendering tree, converted so that its leaves carry their contents; the player
/// and large hulls are the map's clip nodes. All submodels share the same arrays of nodes and differ only in
/// their roots, so asking for a hull copies no nodes. Submodel 0 is the world. The profile given when the
/// hulls are made decides how exactly their slanted planes are measured.
///
/// ```swift
/// let hulls = MapHulls(map)
/// let hull = hulls.hull(ofSubmodel: 0, forBoxSize: SIMD3(32, 32, 56))
/// let trace = hull.trace(from: start, to: end)
/// ```
struct MapHulls: Sendable {
    /// The lowest corner of the box hull 1 was grown by, in world units (`clip_mins` of hull 1, model.c,
    /// `Mod_LoadClipnodes`).
    static let playerClipMinimum = SIMD3<Float>(-16, -16, -24)

    /// The lowest corner of the box hull 2 was grown by, in world units (`clip_mins` of hull 2, model.c,
    /// `Mod_LoadClipnodes`).
    static let largeClipMinimum = SIMD3<Float>(-32, -32, -24)

    /// The map's rendering nodes as hull nodes, which the point hulls of every submodel walk.
    private let pointNodes: [HullNode]

    /// The map's clip nodes as hull nodes, which the player and large hulls of every submodel walk.
    private let clipNodes: [HullNode]

    /// The root of each submodel's point, player and large hull, indexed by submodel.
    private let roots: [(point: ClipChild, player: ClipChild, large: ClipChild)]

    /// Creates the hulls of every submodel of `map`.
    ///
    /// - Parameters:
    ///   - map: The loaded level whose nodes, clip nodes, planes and submodels are converted.
    ///   - profile: The profile the level runs under. The extended profile measures distances to slanted
    ///     planes in double precision, as vkQuake does (ledger L13); see ``HullPlane/measuresInDouble``.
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

    /// The number of submodels, counting the world as submodel 0.
    var submodelCount: Int { roots.count }

    /// Returns the hull of one submodel for a box of `size`.
    ///
    /// The choice follows `SV_HullForEntity`, going by the box's width in x alone: a point hull under 3
    /// units, the player hull up to 32, otherwise the large hull. The hull's ``ClipHull/clipMinimum`` says
    /// how far the box's lowest corner is from the point that the trace follows.
    ///
    /// - Parameters:
    ///   - index: The submodel's number: 0 for the world, then the brush models in file order.
    ///   - size: The size of the box that will move through the hull, as its maximum minus its minimum.
    /// - Returns: The hull. It shares its nodes with every other hull of the same kind.
    func hull(ofSubmodel index: Int, forBoxSize size: SIMD3<Float>) -> ClipHull {
        let roots = roots[index]
        if size.x < 3 { return ClipHull(nodes: pointNodes, root: roots.point, clipMinimum: .zero) }
        if size.x <= 32 { return ClipHull(nodes: clipNodes, root: roots.player, clipMinimum: Self.playerClipMinimum) }
        return ClipHull(nodes: clipNodes, root: roots.large, clipMinimum: Self.largeClipMinimum)
    }

    /// The world's point hull, which `SV_PointContents` walks.
    var worldPointHull: ClipHull { ClipHull(nodes: pointNodes, root: roots[0].point, clipMinimum: .zero) }
}
