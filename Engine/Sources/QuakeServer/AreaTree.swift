// SPDX-License-Identifier: GPL-2.0-or-later
// The tree follows id Software's WinQuake world.c (SV_CreateAreaNode, SV_LinkEdict, SV_UnlinkEdict).
import QuakeVM

/// A fixed 32-node binary split of the level's volume that files every solid entity and trigger
/// under the smallest node its bounds fit in, so traces and touches only test nearby entities.
///
/// Lists keep WinQuake's order: an entity is appended when linked, so relinking moves it to the end.
struct AreaTree: Sendable {
    /// `AREA_DEPTH`: four levels of splits, 31 nodes plus WinQuake's spare slot.
    static let depth = 4

    struct Node: Sendable {
        /// The axis this node splits, or `nil` for a leaf of the tree.
        let axis: Int?
        let distance: Float
        /// The child above the split, then the one below.
        var children: (above: Int, below: Int)?
        var triggers: [EntityID] = []
        var solids: [EntityID] = []
    }

    private(set) var nodes: [Node] = []
    /// Where each linked entity is filed, and whether as a trigger.
    private var placements: [EntityID: (node: Int, isTrigger: Bool)] = [:]

    init(minimum: SIMD3<Float>, maximum: SIMD3<Float>) {
        _ = makeNode(depth: 0, minimum: minimum, maximum: maximum)
    }

    /// `SV_CreateAreaNode`: split the longer horizontal axis at its middle.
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

    func isLinked(_ entity: EntityID) -> Bool { placements[entity] != nil }

    /// Whether an entity is still filed as a trigger in a given node.
    func isTrigger(_ entity: EntityID, in node: Int) -> Bool {
        guard let placement = placements[entity] else { return false }
        return placement.isTrigger && placement.node == node
    }

    /// The first node, walking down from the root, that the bounds cross.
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

    mutating func remove(_ entity: EntityID) {
        guard let placement = placements.removeValue(forKey: entity) else { return }
        if placement.isTrigger {
            nodes[placement.node].triggers.removeAll { $0 == entity }
        } else {
            nodes[placement.node].solids.removeAll { $0 == entity }
        }
    }
}
