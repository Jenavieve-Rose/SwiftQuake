// SPDX-License-Identifier: GPL-2.0-or-later
// Box classification and leaf collection follow id Software's WinQuake mathlib.c (BoxOnPlaneSide) and
// r_efrag.c (R_SplitEntityOnNode).
import QuakeAssets

extension BSPMap {
    /// The sides of a plane that a box reaches.
    ///
    /// ``sides(of:relativeTo:)`` returns one of these for a box and a plane, as WinQuake's
    /// `BoxOnPlaneSide` (`mathlib.c`) returns 1, 2 or 3. A box that the plane cuts through has both
    /// ``front`` and ``back``.
    ///
    /// ```swift
    /// let sides = BSPMap.sides(of: box, relativeTo: planes[node.planeIndex])
    /// if sides.contains(.front) { collectLeaves(from: node.front, touching: box, into: &leaves) }
    /// ```
    struct PlaneSides: OptionSet {
        /// The sides as a bit field: bit 0 for ``front`` and bit 1 for ``back``.
        let rawValue: Int

        /// The box reaches the side of the plane that its normal points to.
        static let front = PlaneSides(rawValue: 1)

        /// The box reaches the side of the plane that its normal points away from.
        static let back = PlaneSides(rawValue: 2)
    }

    /// Returns the non-solid leaves of the world that `box` touches.
    ///
    /// The search walks the world model's tree from its root and goes down each side of a node that
    /// the box reaches, the front side first, as WinQuake's `R_SplitEntityOnNode` (`r_efrag.c`) does.
    /// The client uses the result to find the leaves a static entity lies in, and the renderer to
    /// tell whether a brush model is in a leaf the camera can see.
    ///
    /// ```swift
    /// let placed = BSPBounds(minimum: pose.origin + bounds.minimum, maximum: pose.origin + bounds.maximum)
    /// let leaves = world.map.leaves(touching: placed)
    /// ```
    ///
    /// - Parameter box: The box, in world space.
    /// - Returns: The index of each leaf in the map's `leaves` that the box touches and that isn't
    ///   solid, in the order the tree is walked. It is empty when the box is wholly inside solid.
    package func leaves(touching box: BSPBounds) -> [Int] {
        var leaves: [Int] = []
        collectLeaves(from: world.pointHullRoot, touching: box, into: &leaves)
        return leaves
    }

    /// Appends the non-solid leaves under `child` that `box` touches to `leaves`.
    ///
    /// The function calls itself for each side of a node that the box reaches, front before back.
    ///
    /// - Parameters:
    ///   - child: The node or leaf to search from.
    ///   - box: The box, in world space.
    ///   - leaves: The leaf indices found so far. The function appends to it.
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

    /// Returns the sides of `plane` that `box` reaches.
    ///
    /// This follows WinQuake's `BoxOnPlaneSide` (`mathlib.c`). For a plane that faces along a world
    /// axis, it compares the plane's distance with the box's two faces on that axis. For any other
    /// plane, it compares the distance with the box's corners that are farthest and nearest along
    /// the normal.
    ///
    /// A box that only touches the plane counts as on one side: a box whose lowest face lies in an
    /// axial plane is in front of it, and one whose highest face lies in it is behind.
    ///
    /// - Parameters:
    ///   - box: The box, in the same space as the plane.
    ///   - plane: The plane to test against.
    /// - Returns: ``PlaneSides/front``, ``PlaneSides/back``, or both when the plane cuts the box.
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
