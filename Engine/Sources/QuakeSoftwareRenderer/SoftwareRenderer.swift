// SPDX-License-Identifier: GPL-2.0-or-later
// The frame driver follows id Software's WinQuake r_main.c (R_RenderView_, R_SetupFrame, R_EdgeDrawing)
// and d_init.c (D_SetupFrame). The globals those files share live here as stored properties.
import QuakeAssets
import QuakeClient

/// A point in the 3D view's drawing where the reference harness captures the screen.
public enum RenderStage: String, Sendable, CaseIterable {
    /// The world and brush entities, after the edge scanner.
    case world
    /// Alias models and sprites.
    case models
    /// The weapon in front of the camera.
    case weapon
    case particles
    /// After the underwater warp, if any: what the 2D layer is drawn over.
    case screen
}

/// WinQuake's software renderer: draws a `RenderFrame` into an indexed framebuffer, 320 by 200 unless another
/// video mode is chosen.
///
/// The renderer keeps state between frames as the C one does: frame counters, per-map stamps, the surface
/// cache and the sky. Feed it frames in order; a new level resets the per-map state.
public final class SoftwareRenderer {
    public var settings = RendererSettings()
    /// The video mode (`vid`): the framebuffer and every per-row table follow it, as VID_SetMode's
    /// D_InitCaches and R_ViewChanged do. The surface cache starts again at the new size.
    public var screen = ScreenGeometry.classic {
        didSet {
            guard screen != oldValue else { return }
            allocateScreen()
        }
    }
    /// The screen the last frame left: 3D view, status bar, console and menus.
    public internal(set) var framebuffer: IndexedFramebuffer
    /// A copy of the view the underwater warp reads from (`r_warpbuffer`), kept to avoid reallocating.
    var warpSource: [UInt8]
    /// Whether the camera is under water this frame (`r_dowarp`).
    var warpsView = false

    let colormap: [UInt8]
    /// The status bar, console and centred text, with the pictures they draw.
    var screenOverlay: ScreenOverlay
    /// The 2D layer's pictures; menus draw from the same library.
    public var pictures: PictureLibrary { screenOverlay.pictures }
    /// The players' names, frags and colours, for colour translation and the scoreboard.
    var scores: [PlayerScore] = []
    /// Player colour translations of `colormap`, by shirt and pants colour byte.
    var translations: [Int: [UInt8]] = [:]

    var world: PreparedWorld?
    var frameCount = 0
    var visibleFrameCount = 0
    var oldViewLeaf: Int?
    var projection: ViewProjection
    var view: ViewOrientation
    var time: Double = 0
    var lightStyleValues: [Int] = []
    var lights: [DynamicLight] = []
    /// The draw list for the frame (`cl_visedicts`), with the world as entry 0.
    var entities: [EntityPose] = []
    var models: [ClientModel?] = []
    /// The level's static entities, indexed as `PreparedWorld.staticFragments` refers to them.
    var staticPoses: [EntityPose] = []
    var viewEntityNumber = 0

    // Edge scanning (r_edge.c, r_draw.c).
    var capacity = ScanCapacity()
    /// Pixels of the last frame's view no surface covered: where the background showed through, or a span was
    /// dropped. A sealed level seen from inside leaves none unless a pool ran out.
    public internal(set) var undrawnPixelCount = 0
    /// Faces, brush-clip pieces and spans the last frame dropped because a pool was full.
    public internal(set) var poolRefusalCount = 0
    /// The edge, surface and brush-edge pools as they stand: WinQuake's sizes until a frame needed more.
    public var poolSizes: [3 of Int] { [capacity.edges, capacity.surfaces, capacity.brushEdges] }
    var edges: [ScanEdge]
    var edgeCount = EdgeNode.firstEmitted
    var surfaces: [ScanSurface]
    var surfaceCount = SurfaceSlot.firstFace
    var spans: [Span]
    var spanCount = 0
    var newEdges: [Int?]
    var removeEdges: [Int?]
    var currentKey: Int32 = 0
    var currentBrushKey: Int32 = 0
    var emitter = EdgeEmitterState()
    var brushClip = BrushClipState()
    /// The entity whose faces are being emitted, as an index into `entities`.
    var currentEntity = 0
    var isInSubmodel = false
    var currentRow: Int32 = 0
    var currentRowFloat: Float = 0

    var sky = SkyLayer()
    var surfaceCache: SurfaceCache
    var turbulence = TurbulenceTables()
    var aliasState = AliasDrawState()
    var spriteClip = SpriteClipBuffers()
    var spriteRasterizer = SpriteRasterizer()

    /// Where the last frame's 3D view sits on the screen.
    public var viewRect: PixelRect { projection.rect }

    /// Called after each stage of the 3D view with the screen as it stands, for parity captures.
    public var stageObserver: ((RenderStage, IndexedFramebuffer) -> Void)?

    public init(assets: GameAssets) throws {
        colormap = assets.colormap.table
        screenOverlay = ScreenOverlay(pictures: try PictureLibrary(assets: assets))
        framebuffer = IndexedFramebuffer(width: ViewProjection.screenWidth, height: ViewProjection.screenHeight)
        warpSource = Array(repeating: 0, count: framebuffer.pixels.count)
        surfaceCache = SurfaceCache(byteBudget: ScreenGeometry.classic.surfaceCacheBytes)
        projection = ViewProjection(viewSize: 100, fieldOfView: 90, intermission: false)
        view = ViewOrientation(camera: Camera(), screenEdges: projection.screenEdges)
        edges = Array(repeating: ScanEdge(), count: ScanLimits.edgeCapacity + EdgeNode.firstEmitted)
        surfaces = Array(repeating: ScanSurface(), count: ScanLimits.surfaceCapacity + SurfaceSlot.firstFace)
        spans = Array(repeating: Span(u: 0, v: 0, count: 0, next: nil), count: ScanLimits.spanCapacity)
        newEdges = Array(repeating: nil, count: ViewProjection.screenHeight + 1)
        removeEdges = Array(repeating: nil, count: ViewProjection.screenHeight + 1)
    }

    private func allocateScreen() {
        framebuffer = IndexedFramebuffer(width: screen.width, height: screen.height)
        warpSource = Array(repeating: 0, count: framebuffer.pixels.count)
        newEdges = Array(repeating: nil, count: screen.height + 1)
        removeEdges = Array(repeating: nil, count: screen.height + 1)
        surfaceCache = SurfaceCache(byteBudget: screen.surfaceCacheBytes)
        screenOverlay.state.console.resize(toScreenWidth: screen.width)
        projection = ViewProjection(viewSize: 100, fieldOfView: 90, intermission: false, screen: screen)
    }
}

/// The console variables the software renderer reads, at their WinQuake defaults.
public struct RendererSettings: Sendable, Equatable {
    /// `viewsize`: 100 shows the status bar and inventory, 110 the bar alone, 120 neither.
    public var viewSize: Float = 100
    /// `r_waterwarp`: ripple the view under water.
    public var warpsUnderwater = true
    /// `r_drawentities` and `r_drawviewmodel`.
    public var drawsEntities = true
    public var drawsViewModel = true
    /// `r_clearcolor`: the palette index behind everything.
    public var clearColor: UInt8 = 2
    /// `r_ambient`: light added to every surface.
    public var ambientLight = 0
    /// `con_notifytime`: seconds a console line stays at the top of the view.
    public var notifyTime: Double = 3
    /// `crosshair`, `cl_crossx` and `cl_crossy`: WinQuake's '+' at the centre of the view, nudged by the offset.
    /// Off by default.
    public var crosshair: CrosshairPlacement?
    /// `sw_hudscale`: how many screen pixels each pixel of the status bar, menus, console and centred text
    /// covers. 1 is WinQuake, which draws them pixel for pixel at every resolution; 0 picks the largest whole
    /// number that keeps a 320 by 200 canvas. Never more than that.
    public var hudScale = 1

    public init() {}
}

/// Where V_RenderView draws the crosshair: `cl_crossx` and `cl_crossy` from the view's centre.
public struct CrosshairPlacement: Sendable, Equatable {
    public var x: Float
    public var y: Float

    public init(x: Float = 0, y: Float = 0) {
        self.x = x
        self.y = y
    }
}
