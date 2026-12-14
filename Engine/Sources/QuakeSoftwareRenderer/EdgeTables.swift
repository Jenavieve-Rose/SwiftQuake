// SPDX-License-Identifier: GPL-2.0-or-later
// The scan-line structures follow id Software's WinQuake r_shared.h (edge_t, surf_t, espan_t) and the pool
// sizes of r_shared.h and r_main.c (NUMSTACKEDGES, NUMSTACKSURFACES, MAXSPANS).

import QuakeFoundation

/// A screen-space polygon edge waiting to be scanned (`edge_t`).
///
/// `u` is a 12.20 fixed-point column.
///
/// The edges of one frame live in ``ScanState/edges``, and the links in an edge are indices into that array
/// rather than references. An edge is first filed in the chain of edges that start on its first row, sorted by
/// column. As the scan reaches that row it joins the active list, which is a doubly linked list sorted by
/// column and bracketed by the nodes of ``EdgeNode``. It leaves the list after its last row, through the
/// chain `nextRemoval` builds. Each edge has the surface on its left (`trailingSurface`) and the one on its
/// right (`leadingSurface`), which is how the scan opens and closes spans.
///
/// ```swift
/// var edge = ScanEdge()
/// edge.u = Int32(column * 1_048_576)
/// edge.leadingSurface = scan.surfaceCount
/// scan.file(edge, firstRow: 10, lastRow: 40, sortU: edge.u)
/// ```
struct ScanEdge: Sendable {
    /// The edge's column on the current row, as 12.20 fixed point (`u`).
    var u: Int32 = 0

    /// How far the column moves from one row to the next, as 12.20 fixed point (`u_step`).
    var uStep: Int32 = 0

    /// The index of the previous edge in the active list, sorted by column (`prev`).
    var previous = 0

    /// The index of the next edge: in the active list, or in the chain of edges that start on one row (`next`).
    var next = 0

    /// The surface this edge ends (`surfs[0]`), scanning left to right; 0 for none.
    ///
    /// See ``leadingSurface`` for the surface the edge starts.
    var trailingSurface = 0

    /// The surface this edge starts (`surfs[1]`), scanning left to right; 0 for none.
    ///
    /// See ``trailingSurface`` for the surface the edge ends.
    var leadingSurface = 0

    /// The index of the next edge that leaves the active list after the same row, or `nil` for the last
    /// (`nextremove`).
    var nextRemoval: Int?

    /// The largest 1/z, which is the nearest depth, at either end of the edge (`nearzi`).
    var nearInverseDepth: Float = 0

    /// The world map edge it was emitted for, so later faces sharing that edge can reuse it.
    var owner: Int?
}

/// A polygon whose spans the scanner collects (`surf_t`).
///
/// The edge emitter makes one for each face that has an edge on the screen, in ``ScanState/surfaces``. The
/// scanner links the surfaces that cover the current column into a list sorted by `key`, and records on each
/// surface the spans where it is in front. Afterwards the span drawers read `spans` and the plane of inverse
/// depth (`inverseDepthStepU`, `inverseDepthStepV`, `inverseDepthOrigin`) to texture the surface.
///
/// ```swift
/// var surface = ScanSurface()
/// surface.face = face
/// surface.key = key
/// scan.surfaces[scan.surfaceCount] = surface
/// scan.surfaceCount += 1
/// ```
struct ScanSurface: Sendable {
    /// The index of the next surface in the active stack, nearest first (`next`).
    var next = 0

    /// The index of the previous surface in the active stack (`prev`).
    var previous = 0

    /// The newest span of the chain, linked through `Span.next`.
    var spans: Int?

    /// The sorting key, which orders surfaces by BSP order: the smaller key is in front (`key`).
    var key: Int32 = 0

    /// The column where the surface's span in progress began (`last_u`).
    var lastU: Int32 = 0

    /// The number of edges on this row that have opened the surface without yet closing it (`spanstate`).
    ///
    /// The surface is in a span when it is above 0.
    var spanState: Int32 = 0

    /// How the face is drawn, copied from its ``BrushSurface/flags``, or ``SurfaceFlags/background`` for the
    /// background surface (`flags`).
    var flags: SurfaceFlags = []

    /// The face the surface draws, to find its texture and lighting later (`data`).
    var face = FaceReference(brush: 0, surface: 0)

    /// Index into the frame's entity list; 0 is the world.
    var entity = 0

    /// The largest 1/z of the surface, which is its nearest depth, used to choose a mip level (`nearzi`).
    var nearInverseDepth: Float = 0

    /// A Boolean value that indicates whether the face belongs to a brush submodel rather than the world
    /// (`insubmodel`).
    var isInSubmodel = false

    /// How much 1/z changes for each pixel across the screen, in 1/z per pixel (`d_zistepu`).
    var inverseDepthStepU: Float = 0

    /// How much 1/z changes for each pixel down the screen, in 1/z per pixel (`d_zistepv`).
    var inverseDepthStepV: Float = 0

    /// The 1/z of the surface's plane at screen position (0, 0) (`d_ziorigin`).
    var inverseDepthOrigin: Float = 0
}

/// A face of a brush model: which prepared model, and which surface in it.
///
/// The scanner keeps one in each ``ScanSurface`` so that, when a span is drawn, the renderer can find the
/// face's ``BrushSurface`` without the scanner holding any model data.
///
/// ```swift
/// let face = FaceReference(brush: 0, surface: faceIndex)  // a face of the world
/// ```
struct FaceReference: Sendable, Hashable {
    /// The index of the prepared brush model: 0 is the world, and each submodel follows.
    var brush: Int

    /// The index of the face in that model's ``BrushSurfaces/surfaces``.
    var surface: Int
}

/// A run of pixels on one row that a surface owns (`espan_t`).
///
/// The scanner stores the spans of a frame in ``ScanState/spans``. The spans of one surface form a chain
/// through `next`, starting at ``ScanSurface/spans``, newest first.
///
/// ```swift
/// var index = surface.spans
/// while let current = index {
///     let span = scan.spans[current]
///     drawSpan(from: span.u, row: span.v, count: span.count)
///     index = span.next
/// }
/// ```
struct Span: Sendable {
    /// The column of the span's first pixel, in screen pixels (`u`).
    var u: Int32

    /// The row of the span, in screen pixels (`v`).
    var v: Int32

    /// The number of pixels in the span (`count`).
    var count: Int32

    /// The index in ``ScanState/spans`` of the next span of the same surface, or `nil` for the last in the
    /// chain (`pnext`).
    var next: Int?
}

/// The sizes of the fixed pools WinQuake allocates on the stack each frame.
///
/// These are the classic profile's sizes. ``ScanState`` starts with arrays of these sizes, and
/// ``ScanCapacity`` takes its starting values from them. Under the classic profile they are limits, and a face
/// that would overflow a pool is not drawn. Under the extended profile every pool but the span pool can grow
/// past them.
///
/// ```swift
/// edges = Array(repeating: ScanEdge(), count: ScanLimits.edgeCapacity + EdgeNode.firstEmitted)
/// ```
enum ScanLimits {
    /// The number of edges a classic frame can emit, 2400 (`NUMSTACKEDGES`).
    static let edgeCapacity = EngineProfile.classic.limits.edges.capacity

    /// The number of surfaces a classic frame can emit, 800 (`NUMSTACKSURFACES`).
    static let surfaceCapacity = EngineProfile.classic.limits.surfaces.capacity

    /// The number of spans the span pool holds, under both profiles.
    ///
    /// WinQuake's `MAXSPANS` is 3000, which a large screen fills many times a frame; each time the surfaces are
    /// drawn and the pool starts again. Opaque spans never overlap and each row is drawn once, so when the pool
    /// empties changes no pixel, and a larger pool lets the row bands draw a whole frame at once.
    static let spanCapacity = 65_536

    /// The number of crossing points that clipping one brush-entity face into world leaves can make, 500
    /// (`MAX_BMODEL_VERTS`).
    static let brushVertexCapacity = 500

    /// The number of edges that one brush-entity face and the pieces clipped from it can have, 1000
    /// (`MAX_BMODEL_EDGES`).
    static let brushEdgeCapacity = 1000

    /// The number of visible entities a classic frame draws, 256 (`MAX_VISEDICTS`).
    static let visibleEntityCapacity = EngineProfile.classic.limits.visibleEntities.capacity
}

/// The current sizes of one level's scan pools, and what happens when a frame needs more.
///
/// Under the classic profile the sizes are WinQuake's (``ScanLimits``) and never change, so a face or a piece of
/// a face that doesn't fit is dropped. Under the extended profile the edge, surface and brush-clipping pools
/// start at the same sizes and double when a frame needs more, and the draw list has no limit. The extended
/// profile also closes the rasterizer's one-pixel seams, so large maps leave nothing undrawn (owner ruling
/// D-35).
///
/// ``SoftwareRenderer`` makes one from the level's profile when it prepares the level, and raises the sizes as
/// it enlarges the arrays they describe. A pool that has grown keeps its size until the next level.
///
/// ```swift
/// capacity = ScanCapacity(level.profile)
/// scan.resizePools(to: capacity)
/// ```
struct ScanCapacity: Sendable, Equatable {
    /// The number of edges the edge pool holds, not counting the reserved nodes of ``EdgeNode``.
    var edges = ScanLimits.edgeCapacity

    /// The number of surfaces the surface pool holds, not counting the reserved ones of ``SurfaceSlot``.
    var surfaces = ScanLimits.surfaceCapacity

    /// The number of crossing points that clipping one brush-entity face can make.
    var brushVertices = ScanLimits.brushVertexCapacity

    /// The number of edges the brush-clipping pool holds for one brush-entity face and its pieces.
    var brushEdges = ScanLimits.brushEdgeCapacity

    /// The number of visible entities a frame draws, not counting the world; `Int.max` for no limit.
    var visibleEntities = ScanLimits.visibleEntityCapacity

    /// A Boolean value that indicates whether the edge, surface and brush-clipping pools double instead of
    /// refusing what doesn't fit.
    var grows = false

    /// A Boolean value that indicates whether a one-pixel run of background between two surfaces goes to the
    /// surface on its right.
    ///
    /// WinQuake's fixed-point edges leave such pixels where faces meet at a T-junction, more of them at high
    /// resolutions.
    var closesSeams = false

    /// Creates the classic profile's capacity: WinQuake's sizes, which don't grow, with seams left open.
    init() {}

    /// Creates the starting capacity for a level that runs under `profile`.
    ///
    /// The edge and surface sizes, and whether the pools grow, come from the profile's `EngineLimits`. The
    /// brush-clipping pools start at WinQuake's sizes under both profiles.
    ///
    /// - Parameter profile: The level's engine profile.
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
///
/// They are the first four elements of ``ScanState/edges``, so an emitted edge's index is at least
/// ``firstEmitted``. ``ScanState/resetActiveEdgeTable(for:)`` sets them up at the start of each scan.
///
/// ```swift
/// var edge = scan.edges[EdgeNode.head].next
/// while edge != EdgeNode.tail { edge = scan.edges[edge].next }  // every active edge, left to right
/// ```
enum EdgeNode {
    /// The left end of the active list, at the left edge of the view and showing the background.
    static let head = 0

    /// The right end of the active list, just past the right edge of the view.
    static let tail = 1

    /// The node after `tail`, with a column of -1 so that the step loop stops when it reaches it.
    static let afterTail = 2

    /// The node that ends every chain of new edges, with a column beyond any edge.
    static let sentinel = 3

    /// The index of the first edge the emitter stores, which follows the four nodes.
    static let firstEmitted = 4
}

/// Indices of the reserved surfaces: 0 is unused, 1 is the background.
///
/// They are the first elements of ``ScanState/surfaces``. A surface number of 0 in an edge means no surface.
///
/// ```swift
/// let face = scan.surfaces[SurfaceSlot.firstFace]
/// ```
enum SurfaceSlot {

    /// The background surface behind every face, drawn in the clear colour.
    static let background = 1

    /// The index of the first face's surface, which follows the two reserved ones.
    static let firstFace = 2

    /// The background sorts behind everything (`0x7FFFFFFF`).
    static let backgroundKey = Int32.max
}
