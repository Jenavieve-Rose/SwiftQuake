// SPDX-License-Identifier: GPL-2.0-or-later
// Box classification and leaf collection follow id Software's WinQuake mathlib.c (BoxOnPlaneSide) and
// r_efrag.c (R_SplitEntityOnNode).
import QuakeAssets

extension BSPMap {
    /// Which sides of a plane a box reaches.
    struct PlaneSides: OptionSet {
        let rawValue: Int
        static let front = PlaneSides(rawValue: 1)
        static let back = PlaneSides(rawValue: 2)
    }

    /// The non-solid world leaves a box touches, in front-first tree order.
    package func leaves(touching box: BSPBounds) -> [Int] {
        var leaves: [Int] = []
        collectLeaves(from: world.pointHullRoot, touching: box, into: &leaves)
        return leaves
    }

    private func collectLeaves(from child: BSPChild, touching box: BSPBounds, into leaves: inout [Int]) {
        switch child {
        case .leaf(let index):
            if self.leaves[index].contents != .solid { leaves.append(index) }
        case .node(let index):
            let node = nodes[index]
            let sides = Self.sides(of: box, relativeTo: planes[node.planeIndex])
            if sides.contains(.front) { collectLeaves(from: node.front, touching: box, into: &leaves) }
            if sides.contains(.back) { collectLeaves(from: node.back, touching: box, into: &leaves) }
        }
    }

    static func sides(of box: BSPBounds, relativeTo plane: Plane) -> PlaneSides {
        if let axis = plane.kind.axis {
            if plane.distance <= box.minimum[axis] { return .front }
            if plane.distance >= box.maximum[axis] { return .back }
            return [.front, .back]
        }
        // The box corners nearest and farthest along the normal.
        var farthest: Float = 0
        var nearest: Float = 0
        for axis in 0..<3 {
            let isPositive = plane.normal[axis] >= 0
            farthest += plane.normal[axis] * (isPositive ? box.maximum[axis] : box.minimum[axis])
            nearest += plane.normal[axis] * (isPositive ? box.minimum[axis] : box.maximum[axis])
        }
        var sides: PlaneSides = []
        if farthest >= plane.distance { sides.insert(.front) }
        if nearest < plane.distance { sides.insert(.back) }
        return sides
    }
}
