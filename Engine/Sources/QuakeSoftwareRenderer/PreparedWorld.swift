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
///
/// ``PreparedWorld`` makes one for the world map and one for each other brush model of a level when the level
/// loads. Neither the map nor the tables change afterwards.
///
/// ```swift
/// let brush = PreparedBrush(map: map, tables: BrushSurfaces(map: map))
/// let face = brush.map.faces[0]
/// ```
final class PreparedBrush: Sendable {
    /// The model's geometry: its planes, vertices, edges, faces and the rest of the BSP data.
    let map: BSPMap

    /// The per-face drawing tables built from ``map``.
    let tables: BrushSurfaces

    /// Creates a prepared brush from a map and the tables built from it.
    ///
    /// - Parameters:
    ///   - map: The brush model's geometry.
    ///   - tables: The drawing tables built from `map`.
    init(map: BSPMap, tables: BrushSurfaces) {
        self.map = map
        self.tables = tables
    }
}

/// What WinQuake remembers about a world map edge between faces (`medge_t.cachededgeoffset`).
///
/// Two faces of the world share each map edge. The first to meet it records what happened, so that the
/// second can reuse the scan edge or skip the edge entirely. ``PreparedWorld/edgeCache`` holds one entry for
/// each edge of the world map.
enum EdgeCacheEntry: Sendable {
    /// Clipped part way; never reused.
    case uncacheable

    /// Entirely outside the view, or horizontal on screen, in the given frame.
    ///
    /// - Parameter frame: The frame count of the frame in which the edge was found to be hidden.
    case fullyClipped(frame: Int)

    /// Emitted as this scan edge; valid while that edge's owner is still this map edge.
    ///
    /// - Parameter index: The edge's index in the scan state's edge list.
    case emitted(index: Int)
}

/// The renderer's working copy of a level: frame stamps on nodes, leaves and faces, the edge cache and the
/// static entities filed under the leaves they touch.
///
/// WinQuake keeps these in mutable fields of its read-only model structures. The Swift renderer keeps the
/// level's maps unchanged and holds the per-frame state here instead. Each stamp array is indexed like the
/// map array it shadows (nodes, leaves or faces) and holds the frame count in which the thing was last marked;
/// an entry equal to the current count means "marked this frame", so nothing needs clearing between frames.
/// The renderer makes a value with ``init(world:)`` when a new level arrives and mutates it for the rest of
/// the level.
///
/// ```swift
/// var world = PreparedWorld(world: level)
/// world.fileStaticEntities(frame.staticEntities)
/// let isVisible = world.leafVisibleFrame[leaf] == visibleFrameCount
/// ```
struct PreparedWorld: Sendable {
    /// The level's identity, used to tell when a new level has arrived and the world must be prepared again.
    let identity: UUID

    /// Index 0 is the world map; other `.brush` models follow.
    let brushes: [PreparedBrush]

    /// For each model number of the level, its index in `brushes` (inline models use the world's).
    let brushForModel: [Int: Int]

    /// The parent of each node and leaf of the world map, for walking up the tree.
    let parents: WorldParents

    /// For each node of the world map, the visible-frame count in which it was last marked (`mnode_t.visframe`).
    var nodeVisibleFrame: [Int]

    /// For each leaf of the world map, the visible-frame count in which it was last marked (`mleaf_t.visframe`).
    var leafVisibleFrame: [Int]

    /// The sort key each leaf got this frame; brush entities drawn in that leaf share it.
    var leafKey: [Int32]

    /// For each face of the world map, the frame count in which a visible leaf last listed it
    /// (`msurface_t.visframe`).
    var surfaceVisibleFrame: [Int]

    /// For each face of the world map, the frame count in which a dynamic light last reached it
    /// (`msurface_t.dlightframe`).
    var surfaceLightFrame: [Int]

    /// Which of the frame's dynamic lights reach each face, one bit per light.
    var surfaceLightBits: [UInt64]

    /// What each edge of the world map did when a face first met it, one entry per edge.
    var edgeCache: [EdgeCacheEntry]
    /// For each leaf, the static entities touching it, newest first.
    var staticFragments: [[Int]]
    /// How many of the frame's static entities have been filed.
    var filedStaticCount = 0
    /// The frame each static entity was last added to the draw list.
    var staticVisibleFrame: [Int] = []

    /// The world map: the geometry of the first brush.
    var map: BSPMap { brushes[0].map }

    /// Creates the working copy of a level, with every stamp at 0 and every edge uncacheable.
    ///
    /// Builds a ``PreparedBrush`` for the world map and for each other brush model, and the parent links of
    /// the world's nodes and leaves. The stamp arrays are sized from the world map.
    ///
    /// - Parameter world: The level as the client loaded it: the world map and its models.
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
    ///
    /// Only the entities after the ``filedStaticCount`` already filed are handled, so the whole list can be
    /// passed every frame. Each new entity is pushed onto the front of the list of every leaf it touches that
    /// exists in the world map, and gets an unmarked entry in ``staticVisibleFrame``.
    ///
    /// ```swift
    /// world?.fileStaticEntities(frame.staticEntities)
    /// ```
    ///
    /// - Parameter entities: All the level's static entities so far, in the order they spawned.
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
