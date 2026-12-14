// SPDX-License-Identifier: GPL-2.0-or-later
// The tree follows id Software's WinQuake world.c (SV_CreateAreaNode, SV_LinkEdict, SV_UnlinkEdict).
import QuakeVM

/// A fixed binary split of the level's volume that files every solid entity and trigger under the
/// smallest node its bounds fit in.
///
/// Traces and touch tests walk the tree instead of testing every entity: they visit only the nodes
/// whose part of the level the moving box reaches. ``CollisionWorld`` makes one tree from the world
/// model's bounds when a level loads, and files an entity in it each time the entity is linked.
///
/// The tree's shape never changes after ``init(minimum:maximum:)``. It has 31 nodes: 15 that split
/// their volume in two, and 16 leaves below them. WinQuake's `sv_areanodes` array has 32 slots and
/// leaves the last unused. Each node keeps two lists, ``Node/triggers`` and ``Node/solids``. An entity
/// whose bounds cross a node's split is filed at that node; one that fits on one side goes further
/// down, as far as a leaf.
///
/// Lists keep WinQuake's order: an entity is appended when linked, so relinking moves it to the end.
///
/// ```swift
/// var areas = AreaTree(minimum: bounds.minimum, maximum: bounds.maximum)
/// areas.insert(entity, minimum: minimum, maximum: maximum, isTrigger: false)
/// let nearby = areas.nodes[areas.node(for: minimum, maximum)].solids
/// ```
struct AreaTree: Sendable {
    /// The number of levels of splits above the leaves (`AREA_DEPTH`).
    ///
    /// Four levels of splits make 15 splitting nodes and 16 leaves.
    static let depth = 4

    /// A part of the level's volume, with the entities filed under it.
    ///
    /// A node either splits its volume in two along a horizontal axis, and has two children, or is a
    /// leaf. The tree never splits along the vertical axis. An entity is in at most one list of one
    /// node: the node ``AreaTree/node(for:_:)`` finds for its bounds.
    ///
    /// ```swift
    /// let node = areas.nodes[index]
    /// guard let axis = node.axis, let children = node.children else { return }
    /// if boxMaximum[axis] > node.distance { visit(children.above) }
    /// if boxMinimum[axis] < node.distance { visit(children.below) }
    /// ```
    struct Node: Sendable {
        /// The axis the node splits its volume along (0 for x, 1 for y), or `nil` for a leaf of the tree.
        let axis: Int?

        /// The coordinate along ``axis`` where the node splits its volume, in world units.
        ///
        /// A leaf has 0 here, which means nothing.
        let distance: Float

        /// The indices in ``AreaTree/nodes`` of the node's two children, or `nil` for a leaf.
        ///
        /// `above` covers the half with coordinates greater than ``distance``, and `below` the half with
        /// coordinates less than it.
        var children: (above: Int, below: Int)?

        /// The triggers filed at this node, in the order they were linked.
        ///
        /// These are the entities that were linked with a `solid` of `SOLID_TRIGGER`. An entity that
        /// overlaps one runs its touch function.
        var triggers: [EntityID] = []

        /// The entities filed at this node that a trace can hit, in the order they were linked.
        var solids: [EntityID] = []
    }

    /// The tree's nodes, with the root at index 0.
    ///
    /// The nodes are in the order `SV_CreateAreaNode` makes them: a node, then everything above its
    /// split, then everything below it.
    private(set) var nodes: [Node] = []

    /// The node each linked entity is filed at, and whether it is in that node's list of triggers.
    ///
    /// An entity that isn't linked has no entry.
    private var placements: [EntityID: (node: Int, isTrigger: Bool)] = [:]

    /// Creates an empty tree that divides the box from `minimum` to `maximum`.
    ///
    /// - Parameters:
    ///   - minimum: The lowest corner of the level's volume, in world units.
    ///   - maximum: The highest corner of the level's volume, in world units.
    init(minimum: SIMD3<Float>, maximum: SIMD3<Float>) {
        _ = makeNode(depth: 0, minimum: minimum, maximum: maximum)
    }

    /// Appends the node for a volume and, above the last level, the nodes of its two halves; returns
    /// the new node's index.
    ///
    /// The node splits whichever of the x and y axes the volume is longer along, at the middle. The
    /// function follows WinQuake's `SV_CreateAreaNode` (`world.c`), and works the middle out in double
    /// precision as the C does.
    ///
    /// - Parameters:
    ///   - depth: The number of splits above this node: 0 for the root. A node ``AreaTree/depth``
    ///     splits down is a leaf.
    ///   - minimum: The lowest corner of the node's volume.
    ///   - maximum: The highest corner of the node's volume.
    /// - Returns: The index of the new node in ``nodes``.
    private mutating func makeNode(depth: Int, minimum: SIMD3<Float>, maximum: SIMD3<Float>) -> Int {
        let index = nodes.count
        guard depth < Self.depth else {
            nodes.append(Node(axis: nil, distance: 0))
            return index
        }
        let size = maximum - minimum
        let axis = size.x > size.y ? 0 : 1
        let distance = Float(0.5 * Double(maximum[axis] + minimum[axis]))
        nodes.append(Node(axis: axis, distance: distance))
        var upperMinimum = minimum
        var lowerMaximum = maximum
        upperMinimum[axis] = distance
        lowerMaximum[axis] = distance
        let above = makeNode(depth: depth + 1, minimum: upperMinimum, maximum: maximum)
        let below = makeNode(depth: depth + 1, minimum: minimum, maximum: lowerMaximum)
        nodes[index].children = (above, below)
        return index
    }

    /// Returns `true` if `entity` is still filed as a trigger at `node`; otherwise, `false`.
    ///
    /// The touch pass walks a copy of a node's triggers while touch functions run. It asks this before
    /// each one, to skip a trigger that a touch function has since removed, moved to another node or
    /// made solid.
    ///
    /// - Parameters:
    ///   - entity: The entity to look for.
    ///   - node: The index of a node in ``nodes``.
    /// - Returns: `true` if the entity is in the list of triggers of that node.
    func isTrigger(_ entity: EntityID, in node: Int) -> Bool {
        guard let placement = placements[entity] else { return false }
        return placement.isTrigger && placement.node == node
    }

    /// Returns the index of the node an entity with the given bounds is filed at.
    ///
    /// The walk starts at the root and goes down while the bounds lie wholly on one side of a node's
    /// split. It stops at the first node whose split the bounds cross or touch, or at a leaf.
    ///
    /// - Parameters:
    ///   - minimum: The lowest corner of the bounds, in world units.
    ///   - maximum: The highest corner of the bounds, in world units.
    /// - Returns: The index of the node in ``nodes``.
    func node(for minimum: SIMD3<Float>, _ maximum: SIMD3<Float>) -> Int {
        var index = 0
        while let axis = nodes[index].axis, let children = nodes[index].children {
            if minimum[axis] > nodes[index].distance {
                index = children.above
            } else if maximum[axis] < nodes[index].distance {
                index = children.below
            } else {
                break
            }
        }
        return index
    }

    /// Files `entity` at the end of a list of the node its bounds fit in.
    ///
    /// An entity that is already filed is removed first, so relinking an entity moves it to the end of
    /// its list, as WinQuake's `SV_LinkEdict` does.
    ///
    /// ```swift
    /// areas.insert(entity, minimum: minimum, maximum: maximum, isTrigger: isTrigger)
    /// ```
    ///
    /// - Parameters:
    ///   - entity: The entity to file.
    ///   - minimum: The lowest corner of the entity's bounds, in world units.
    ///   - maximum: The highest corner of the entity's bounds, in world units.
    ///   - isTrigger: `true` to file the entity in the node's ``Node/triggers``, or `false` to file it
    ///     in the node's ``Node/solids``.
    mutating func insert(_ entity: EntityID, minimum: SIMD3<Float>, maximum: SIMD3<Float>, isTrigger: Bool) {
        remove(entity)
        let index = node(for: minimum, maximum)
        if isTrigger {
            nodes[index].triggers.append(entity)
        } else {
            nodes[index].solids.append(entity)
        }
        placements[entity] = (index, isTrigger)
    }

    /// Takes `entity` out of the list it is filed in.
    ///
    /// Removing an entity that isn't filed does nothing. WinQuake does this in `SV_UnlinkEdict`.
    ///
    /// - Parameter entity: The entity to take out.
    mutating func remove(_ entity: EntityID) {
        guard let placement = placements.removeValue(forKey: entity) else { return }
        if placement.isTrigger {
            nodes[placement.node].triggers.removeAll { $0 == entity }
        } else {
            nodes[placement.node].solids.removeAll { $0 == entity }
        }
    }
}
