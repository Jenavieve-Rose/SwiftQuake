// SPDX-License-Identifier: GPL-2.0-or-later
// Per-map renderer state follows the mutable fields of id Software's WinQuake model.h (mnode_t.visframe,
// mleaf_t.key and efrags, msurface_t.visframe, dlightframe and dlightbits, medge_t.cachededgeoffset)
// and r_efrag.c (R_AddEfrags, which pushes each new fragment onto the front of its leaf's list).
import Foundation
import QuakeAssets
import QuakeClient

/// A brush model and the drawing tables prepared from it.
///
/// A class, so that taking a level's brush for each face shares it: `BSPMap` is a struct of many arrays, and
/// copying it retained and released each one, about 3% of a software frame (Docs/performance.md).
final class PreparedBrush: Sendable {
    let map: BSPMap
    let tables: BrushSurfaces

    init(map: BSPMap, tables: BrushSurfaces) {
        self.map = map
        self.tables = tables
    }
}

/// What WinQuake remembers about a world map edge between faces (`medge_t.cachededgeoffset`).
enum EdgeCacheEntry: Sendable {
    /// Clipped part way; never reused.
    case uncacheable
    /// Entirely outside the view, or horizontal on screen, in the given frame.
    case fullyClipped(frame: Int)
    /// Emitted as this scan edge; valid while that edge's owner is still this map edge.
    case emitted(index: Int)
}

/// The renderer's working copy of a level: frame stamps on nodes, leaves and faces, the edge cache and the
/// static entities filed under the leaves they touch.
struct PreparedWorld: Sendable {
    let identity: UUID
    /// Index 0 is the world map; other `.brush` models follow.
    let brushes: [PreparedBrush]
    /// For each model number of the level, its index in `brushes` (inline models use the world's).
    let brushForModel: [Int: Int]
    let parents: WorldParents
    var nodeVisibleFrame: [Int]
    var leafVisibleFrame: [Int]
    /// The sort key each leaf got this frame; brush entities drawn in that leaf share it.
    var leafKey: [Int32]
    var surfaceVisibleFrame: [Int]
    var surfaceLightFrame: [Int]
    /// Which of the frame's dynamic lights reach each face, one bit per light.
    var surfaceLightBits: [UInt64]
    var edgeCache: [EdgeCacheEntry]
    /// For each leaf, the static entities touching it, newest first.
    var staticFragments: [[Int]]
    /// How many of the frame's static entities have been filed.
    var filedStaticCount = 0
    /// The frame each static entity was last added to the draw list.
    var staticVisibleFrame: [Int] = []

    var map: BSPMap { brushes[0].map }

    init(world: ClientWorld) {
        identity = world.identity
        var brushes = [PreparedBrush(map: world.map, tables: BrushSurfaces(map: world.map))]
        var brushForModel: [Int: Int] = [:]
        for (number, model) in world.models.enumerated() {
            switch model {
            case .worldBrush:
                brushForModel[number] = 0
            case .brush(let map):
                brushForModel[number] = brushes.count
                brushes.append(PreparedBrush(map: map, tables: BrushSurfaces(map: map)))
            case .alias, .sprite, nil:
                continue
            }
        }
        self.brushes = brushes
        self.brushForModel = brushForModel
        let map = world.map
        parents = WorldParents(map: map)
        nodeVisibleFrame = Array(repeating: 0, count: map.nodes.count)
        leafVisibleFrame = Array(repeating: 0, count: map.leaves.count)
        leafKey = Array(repeating: 0, count: map.leaves.count)
        surfaceVisibleFrame = Array(repeating: 0, count: map.faces.count)
        surfaceLightFrame = Array(repeating: 0, count: map.faces.count)
        surfaceLightBits = Array(repeating: 0, count: map.faces.count)
        edgeCache = Array(repeating: .uncacheable, count: map.edges.count)
        staticFragments = Array(repeating: [], count: map.leaves.count)
    }

    /// Files static entities that spawned since the last frame under each leaf they reach (`R_AddEfrags`).
    mutating func fileStaticEntities(_ entities: [StaticEntity]) {
        guard entities.count > filedStaticCount else { return }
        for index in filedStaticCount..<entities.count {
            for leaf in entities[index].leaves where staticFragments.indices.contains(leaf) {
                staticFragments[leaf].insert(index, at: 0)
            }
            staticVisibleFrame.append(0)
        }
        filedStaticCount = entities.count
    }
}
