// SPDX-License-Identifier: GPL-2.0-or-later
// The scan-line structures follow id Software's WinQuake r_shared.h (edge_t, surf_t, espan_t) and the pool
// sizes of r_shared.h and r_main.c (NUMSTACKEDGES, NUMSTACKSURFACES, MAXSPANS).

import QuakeFoundation

/// A screen-space polygon edge waiting to be scanned (`edge_t`). `u` is a 12.20 fixed-point column.
struct ScanEdge: Sendable {
    var u: Int32 = 0
    var uStep: Int32 = 0
    var previous = 0
    var next = 0
    /// The surface this edge ends (`surfs[0]`) and starts (`surfs[1]`), scanning left to right; 0 for none.
    var trailingSurface = 0
    var leadingSurface = 0
    /// The next edge that leaves the active list on the same row.
    var nextRemoval: Int?
    var nearInverseDepth: Float = 0
    /// The world map edge it was emitted for, so later faces sharing that edge can reuse it.
    var owner: Int?
}

/// A polygon whose spans the scanner collects (`surf_t`).
struct ScanSurface: Sendable {
    var next = 0
    var previous = 0
    /// The newest span of the chain, linked through `Span.next`.
    var spans: Int?
    var key: Int32 = 0
    var lastU: Int32 = 0
    var spanState: Int32 = 0
    var flags: SurfaceFlags = []
    var face = FaceReference(brush: 0, surface: 0)
    /// Index into the frame's entity list; 0 is the world.
    var entity = 0
    var nearInverseDepth: Float = 0
    var isInSubmodel = false
    var inverseDepthStepU: Float = 0
    var inverseDepthStepV: Float = 0
    var inverseDepthOrigin: Float = 0
}

/// A face of a brush model: which prepared model, and which surface in it.
struct FaceReference: Sendable, Hashable {
    var brush: Int
    var surface: Int
}

/// A run of pixels on one row that a surface owns (`espan_t`).
struct Span: Sendable {
    var u: Int32
    var v: Int32
    var count: Int32
    var next: Int?
}

/// The fixed pools WinQuake allocates on the stack each frame, and the reserved list nodes.
enum ScanLimits {
    static let edgeCapacity = EngineProfile.classic.limits.edges.capacity
    static let surfaceCapacity = EngineProfile.classic.limits.surfaces.capacity
    /// WinQuake's `MAXSPANS` is 3000, which a large screen fills many times a frame; each time the surfaces are
    /// drawn and the pool starts again. Opaque spans never overlap and each row is drawn once, so when the pool
    /// empties changes no pixel, and a larger pool lets the row bands draw a whole frame at once.
    static let spanCapacity = 65_536
    /// Faces per brush entity after clipping into world leaves (`MAX_BMODEL_VERTS`, `MAX_BMODEL_EDGES`).
    static let brushVertexCapacity = 500
    static let brushEdgeCapacity = 1000
    /// The visible-entity list holds at most this many entries (`MAX_VISEDICTS`).
    static let visibleEntityCapacity = EngineProfile.classic.limits.visibleEntities.capacity
}

/// The pools of one level: WinQuake's fixed sizes under the classic profile. Under the extended profile the edge,
/// surface and brush-clipping pools and the draw list grow when a frame needs more, and the rasterizer's
/// one-pixel seams are closed, so large maps leave nothing undrawn (owner ruling D-35).
struct ScanCapacity: Sendable, Equatable {
    var edges = ScanLimits.edgeCapacity
    var surfaces = ScanLimits.surfaceCapacity
    var brushVertices = ScanLimits.brushVertexCapacity
    var brushEdges = ScanLimits.brushEdgeCapacity
    var visibleEntities = ScanLimits.visibleEntityCapacity
    var grows = false
    /// Whether a one-pixel run of background between two surfaces goes to the surface on its right. WinQuake's
    /// fixed-point edges leave such pixels where faces meet at a T-junction, more of them at high resolutions.
    var closesSeams = false

    init() {}

    init(_ profile: EngineProfile) {
        let limits = profile.limits
        closesSeams = profile == .extended
        edges = limits.edges.capacity
        surfaces = limits.surfaces.capacity
        grows = limits.edges.overflow == .grows
        if limits.visibleEntities.overflow == .grows { visibleEntities = .max }
    }
}

/// Indices of the four list nodes that bracket the active edge table, ahead of the emitted edges.
enum EdgeNode {
    static let head = 0
    static let tail = 1
    static let afterTail = 2
    static let sentinel = 3
    static let firstEmitted = 4
}

/// Indices of the reserved surfaces: 0 is unused, 1 is the background.
enum SurfaceSlot {
    static let none = 0
    static let background = 1
    static let firstFace = 2
    /// The background sorts behind everything (`0x7FFFFFFF`).
    static let backgroundKey = Int32.max
}
