// SPDX-License-Identifier: GPL-2.0-or-later
// The frame driver follows id Software's WinQuake r_main.c (R_RenderView_, R_SetupFrame, R_EdgeDrawing)
// and d_init.c (D_SetupFrame). The globals those files share live here as stored properties.
import QuakeAssets
import QuakeClient

/// A point in the drawing of the 3D view at which the reference harness captures the screen.
///
/// ``SoftwareRenderer/renderView(_:)`` calls ``SoftwareRenderer/stageObserver`` once for each stage of every
/// frame, in the order the cases are declared, with the screen as it stands at that point. A stage is
/// reported even when nothing was drawn in it. `quaketool`'s render capture puts the raw value in the name
/// of the file it saves for the stage.
///
/// ```swift
/// var screens: [RenderStage: IndexedFramebuffer] = [:]
/// renderer.stageObserver = { stage, framebuffer in screens[stage] = framebuffer }
/// renderer.renderView(frame)
/// let world = screens[.world]
/// ```
public enum RenderStage: String, Sendable, CaseIterable {
    /// The world and the brush entities, after the edge scanner has filled their spans.
    case world

    /// The alias models and sprites, drawn over the world.
    case models

    /// The weapon in front of the camera.
    case weapon

    /// The particles.
    case particles

    /// The finished 3D view, after the underwater warp if there is one: what the 2D layer is drawn over.
    case screen
}

/// WinQuake's software renderer, which draws a `RenderFrame` into a screen of palette indices.
///
/// The screen is 320 by 200 unless another video mode is chosen with ``screen``. Make one renderer for a
/// game's assets and give it every frame in order: like the C renderer, it keeps state between frames (the
/// frame counters, the per-level stamps in ``world``, the ``surfaceCache`` and the ``sky``). A frame from a
/// different level resets the per-level state by itself, and takes the pool sizes in ``capacity`` from the
/// level's profile: WinQuake's fixed sizes for classic, and pools that grow for extended.
///
/// ``render(_:)`` draws a whole frame and ``renderView(_:)`` the 3D view alone; both leave the result in
/// ``framebuffer``, and the frame's own palette turns its indices into colours. The frame driver follows
/// WinQuake's `R_RenderView_`, `R_SetupFrame` and `R_EdgeDrawing` (`r_main.c`) and `D_SetupFrame`
/// (`d_init.c`). The globals those files share are this class's stored properties:
///
/// - What the caller chooses: ``settings`` and ``screen``.
/// - What a frame brings: ``time``, ``lights``, ``lightStyleValues``, ``entities``, ``models``, ``scores``
///   and ``staticPoses``, copied from the `RenderFrame` so the drawing code reads them without passing them
///   about.
/// - Where the camera is: ``projection`` places the view on the screen and ``view`` holds the camera's axes
///   and frustum.
/// - The scan-line pass over the world and brush entities: ``capacity``, ``scan``, ``emitter``,
///   ``brushClip``, ``currentKey``, ``currentBrushKey``, ``currentEntity`` and ``isInSubmodel``. What the pass
///   left out is reported by ``undrawnPixelCount``, ``poolRefusalCount`` and ``poolSizes``.
/// - The pass over models, sprites and particles: ``aliasState``, ``spriteClip``, ``spriteRasterizer`` and
///   ``bandDraws``, which holds their rows until the screen's bands draw them.
///
/// ```swift
/// let renderer = try SoftwareRenderer(assets: assets)
/// renderer.screen = ScreenGeometry(width: 640, height: 480)
/// renderer.render(frame)
/// let indices = renderer.framebuffer.pixels
/// ```
public final class SoftwareRenderer {
    /// The console variables the renderer reads, such as `viewsize` and `r_waterwarp`.
    ///
    /// A change takes effect with the next frame.
    public var settings = RendererSettings()

    /// The video mode (`vid`): the size of the framebuffer and the shape of the display it is shown on.
    ///
    /// The framebuffer and every per-row table follow the mode, as `VID_SetMode`'s `D_InitCaches` and
    /// `R_ViewChanged` make them in WinQuake. Setting a different geometry makes a new, empty
    /// ``framebuffer`` and warp copy, resizes the scanner's per-row edge lists, starts an empty
    /// ``surfaceCache`` with the new mode's byte budget, wraps the console's text to the new width and
    /// resets ``projection`` to a full view until the next frame sets it. Setting the value it already has
    /// does nothing.
    public var screen = ScreenGeometry.classic {
        didSet {
            guard screen != oldValue else { return }
            allocateScreen()
        }
    }

    /// The screen the last frame left: the 3D view, with the status bar, console and menus over it.
    ///
    /// ``renderView(_:)`` leaves the 3D view alone. The pixels are palette indices; the framebuffer also holds
    /// the frame's depth buffer.
    public internal(set) var framebuffer: IndexedFramebuffer

    /// A copy of the screen that the underwater warp reads from while it writes the framebuffer
    /// (`r_warpbuffer`).
    ///
    /// It is kept between frames to avoid allocating one for each warped frame, and always has as many
    /// bytes as the framebuffer has pixels.
    var warpSource: [UInt8]

    /// A Boolean value that indicates whether the 3D view is warped this frame (`r_dowarp`).
    ///
    /// It is `true` when ``RendererSettings/warpsUnderwater`` is set and the contents of the camera's leaf
    /// are `BSPContents.water` or a kind with a lower raw value, such as slime or lava.
    var warpsView = false

    /// The shading table from `gfx/colormap.lmp`: 64 rows of 256 palette indices, one row for each light
    /// level.
    ///
    /// The entry at `row * 256 + colour` is the palette index that `colour` takes at that light level. Row 0
    /// is the brightest.
    let colormap: [UInt8]

    /// The 2D layer: the status bar, console and centred text, with the pictures they draw.
    var screenOverlay: ScreenOverlay

    /// The players' names, frags and colours, by player slot, from the frame's HUD state.
    ///
    /// ``colormap(forEntity:isViewModel:)`` reads a player's colours from here to translate the player's
    /// skin.
    var scores: [PlayerScore] = []

    /// The colour translations of ``colormap`` made so far, by a player's colour byte.
    ///
    /// The byte has the shirt colour in its high four bits and the pants colour in its low four. A table is
    /// made the first time a player with those colours is drawn and kept for the renderer's lifetime.
    var translations: [Int: [UInt8]] = [:]

    /// The renderer's working copy of the level being drawn, or `nil` before the first frame.
    var world: PreparedWorld?

    /// The number of frames drawn so far (`r_framecount`).
    ///
    /// Faces, lights, static entities and cached edges are stamped with this number to mark them as seen in
    /// the current frame, so nothing needs clearing between frames.
    var frameCount = 0

    /// The number of times the visible leaves have been marked (`r_visframecount`).
    ///
    /// ``markLeaves(viewLeaf:visible:)`` adds one each time the camera enters another leaf and stamps the
    /// nodes and leaves that can be seen from it with the new number.
    var visibleFrameCount = 0

    /// The leaf the camera was in when the visible leaves were last marked (`r_oldviewleaf`), or `nil` when a
    /// new level must mark them afresh.
    var oldViewLeaf: Int?

    /// The 3D view's place on the screen and the constants that project onto it, set for each frame.
    var projection: ViewProjection

    /// The camera's position, axes and frustum this frame.
    ///
    /// Brush entities rotate the axes in place while their faces are emitted and drawn, then put them back.
    var view: ViewOrientation

    /// The client's time for the frame being drawn, in seconds.
    ///
    /// Texture animation, the liquid ripple and the lifetime of dynamic lights are measured against it.
    var time: Double = 0

    /// The brightness of each light style this frame (`d_lightstylevalue`); 256 is normal.
    var lightStyleValues: [Int] = []

    /// The frame's dynamic lights.
    ///
    /// A light's position in this array is the number of its bit in a face's light bits.
    var lights: [DynamicLight] = []

    /// The draw list for the frame (`cl_visedicts`), with the world as entry 0.
    ///
    /// The frame's visible entities follow the world. The world walk then appends each static entity it finds
    /// in a visible leaf. Without the world, the list holds ``ScanCapacity/visibleEntities`` at most.
    var entities: [EntityPose] = []

    /// The level's models, indexed by an entity's model number; `nil` for a model that didn't load.
    var models: [ClientModel?] = []

    /// The level's static entities, indexed as ``PreparedWorld/staticFragments`` refers to them.
    var staticPoses: [EntityPose] = []

    // Edge scanning (r_edge.c, r_draw.c).

    /// The sizes the scan-line pools have now, and whether they may grow.
    ///
    /// A new level sets them from its profile. Under the classic profile they then stay at WinQuake's sizes.
    /// Under the extended profile the edge, surface and brush-clipping sizes double whenever a frame needs more,
    /// and keep the larger size until the next level.
    var capacity = ScanCapacity()

    /// The number of pixels of the last frame's view that no surface covered.
    ///
    /// They are the pixels where the background showed through or a span was dropped. A sealed level seen from
    /// inside leaves none unless a pool ran out, except under the classic profile for the single pixels
    /// WinQuake's rasterizer leaves between faces, which the extended profile closes
    /// (``ScanCapacity/closesSeams``). The count covers the world and the brush entities, before models,
    /// sprites and particles are drawn over them.
    public var undrawnPixelCount: Int { scan.undrawnPixelCount }

    /// The number of faces, brush-clip pieces and spans the last frame dropped because a pool was full.
    public var poolRefusalCount: Int { scan.poolRefusalCount }

    /// The sizes of the edge, surface and brush-edge pools as they stand, in that order.
    ///
    /// They are WinQuake's sizes (2400, 800 and 1000) until a frame of an extended level needs more. A new
    /// level puts them back.
    public var poolSizes: [3 of Int] { [capacity.edges, capacity.surfaces, capacity.brushEdges] }

    /// The scanner's pools of edges, surfaces and spans, and the per-row lists of edges, for one frame.
    var scan: ScanState

    /// The sort key the next world surface takes (`r_currentkey`).
    ///
    /// The world is walked front to back and the key grows as it goes, so the scanner puts a surface with a
    /// lower key in front. A brush entity that lies in one leaf borrows that leaf's key.
    var currentKey: Int32 = 0

    /// The sort key of the leaf that the piece of a brush entity's face being emitted lies in
    /// (`r_currentbkey`).
    var currentBrushKey: Int32 = 0

    /// The values that emitting and clipping an edge share between the edges of one face.
    var emitter = EdgeEmitterState()

    /// The edge pool used to cut a brush entity's faces along the world's planes.
    var brushClip = BrushClipState()

    /// The entity whose faces are being emitted, as an index into ``entities``.
    var currentEntity = 0

    /// A Boolean value that indicates whether the faces being emitted belong to a brush entity and not to
    /// the world (`insubmodel`).
    var isInSubmodel = false

    /// The two cloud layers of the level's sky and the tile made from them each frame.
    var sky = SkyLayer()

    /// The lit surfaces kept from earlier frames.
    var surfaceCache: SurfaceCache

    /// The sine tables that liquids and the underwater warp ripple by.
    var turbulence = TurbulenceTables()

    /// The working buffers for drawing alias models, allocated once.
    var aliasState = AliasDrawState()

    /// The model rows and points, sprite spans and particle rows waiting for the row bands to draw them.
    var bandDraws = BandDrawRecorder()

    /// The corner lists and projected points the sprite clipper works in.
    var spriteClip = SpriteClipBuffers()

    /// The sprite rasterizer and the span list it fills for each sprite.
    var spriteRasterizer = SpriteRasterizer()

    /// The rectangle of the screen that the last frame's 3D view covers, in pixels.
    public var viewRect: PixelRect { projection.rect }

    /// A closure the renderer calls after each stage of the 3D view, for parity captures.
    ///
    /// The closure takes the stage just finished and the screen as it stands. It is called on the thread
    /// that called ``renderView(_:)``, once for every ``RenderStage`` in each frame, and returns before the
    /// next stage is drawn. `nil`, the default, reports nothing.
    public var stageObserver: ((RenderStage, IndexedFramebuffer) -> Void)?

    /// Creates a renderer that draws with a game's colormap and pictures on a 320 by 200 screen.
    ///
    /// ```swift
    /// let renderer = try SoftwareRenderer(assets: assets)
    /// renderer.settings.viewSize = 120
    /// renderer.renderView(frame)
    /// ```
    ///
    /// - Parameter assets: The game's files: the source of the colormap, `gfx.wad` and the `.lmp` pictures
    ///   of the 2D layer.
    /// - Throws: The error ``PictureLibrary/init(assets:)`` throws when `gfx.wad` or one of its pictures
    ///   can't be read, or a `MalformedDataError` when the wad has no `conchars` character sheet.
    public init(assets: GameAssets) throws {
        colormap = assets.colormap.table
        screenOverlay = ScreenOverlay(pictures: try PictureLibrary(assets: assets))
        framebuffer = IndexedFramebuffer(width: ViewProjection.screenWidth, height: ViewProjection.screenHeight)
        warpSource = Array(repeating: 0, count: framebuffer.pixels.count)
        surfaceCache = SurfaceCache(byteBudget: ScreenGeometry.classic.surfaceCacheBytes)
        projection = ViewProjection(viewSize: 100, fieldOfView: 90, intermission: false)
        view = ViewOrientation(camera: Camera(), screenEdges: projection.screenEdges)
        scan = ScanState(screenHeight: ViewProjection.screenHeight)
    }

    /// Makes the framebuffer and everything sized by it afresh for the video mode in ``screen``.
    ///
    /// The new framebuffer and warp copy start as zeros, the surface cache starts empty, and the projection
    /// is a full view with a 90-degree field of view until the next frame sets its own.
    private func allocateScreen() {
        framebuffer = IndexedFramebuffer(width: screen.width, height: screen.height)
        warpSource = Array(repeating: 0, count: framebuffer.pixels.count)
        scan.resizeRows(toScreenHeight: screen.height)
        surfaceCache = SurfaceCache(byteBudget: screen.surfaceCacheBytes)
        screenOverlay.state.console.resize(toScreenWidth: screen.width)
        projection = ViewProjection(viewSize: 100, fieldOfView: 90, intermission: false, screen: screen)
    }
}

/// The console variables the renderers read, at their WinQuake defaults.
///
/// The host copies the values of the console variables into one of these and hands it to the renderer; the
/// software and Metal renderers read the same settings. Each property names the variable it mirrors.
///
/// ```swift
/// var settings = RendererSettings()
/// settings.viewSize = 110
/// settings.crosshair = CrosshairPlacement()
/// renderer.settings = settings
/// ```
public struct RendererSettings: Sendable, Equatable {
    /// The size of the 3D view (`viewsize`), as a percentage of the screen.
    ///
    /// 100 shows the status bar and the inventory, 110 the bar alone and 120 neither. Below 100 the view
    /// shrinks towards the middle of the screen.
    public var viewSize: Float = 100

    /// A Boolean value that indicates whether the view ripples when the camera is under water
    /// (`r_waterwarp`).
    public var warpsUnderwater = true

    /// A Boolean value that indicates whether entities are drawn (`r_drawentities`): brush entities, alias
    /// models and sprites.
    public var drawsEntities = true

    /// A Boolean value that indicates whether the weapon in front of the camera is drawn
    /// (`r_drawviewmodel`).
    public var drawsViewModel = true

    /// The palette index behind everything (`r_clearcolor`), which shows wherever no face covers the view.
    public var clearColor: UInt8 = 2

    /// The light added to every surface (`r_ambient`), on the lightmaps' scale of 0 to 255.
    public var ambientLight = 0

    /// The number of seconds a console line stays at the top of the view (`con_notifytime`).
    public var notifyTime: Double = 3

    /// Where the crosshair is drawn (`crosshair`, `cl_crossx` and `cl_crossy`), or `nil` for none.
    ///
    /// The crosshair is WinQuake's '+' at the centre of the view, nudged by the placement's offset. It is
    /// off by default.
    public var crosshair: CrosshairPlacement?

    /// The number of screen pixels that each pixel of the status bar, menus, console and centred text
    /// covers (`sw_hudscale`).
    ///
    /// 1 is WinQuake, which draws them pixel for pixel at every resolution. 0 picks the largest whole number
    /// that keeps a 320 by 200 canvas, and a larger value is never allowed to go past that number.
    public var hudScale = 1

    /// Creates the settings with every variable at its WinQuake default.
    public init() {}
}

/// The place `V_RenderView` draws the crosshair, as an offset from the centre of the 3D view.
///
/// The offsets are WinQuake's `cl_crossx` and `cl_crossy`, in pixels of the 2D layer. The corner of the '+'
/// glyph goes at the view's centre plus the offset.
///
/// ```swift
/// settings.crosshair = CrosshairPlacement(x: 0, y: 0)
/// ```
public struct CrosshairPlacement: Sendable, Equatable {
    /// The offset to the right of the view's centre (`cl_crossx`), in pixels of the 2D layer.
    public var x: Float

    /// The offset below the view's centre (`cl_crossy`), in pixels of the 2D layer.
    public var y: Float

    /// Creates a placement `x` pixels right of and `y` pixels below the centre of the view.
    ///
    /// - Parameters:
    ///   - x: The offset to the right, in pixels of the 2D layer; negative values move left.
    ///   - y: The offset downwards, in pixels of the 2D layer; negative values move up.
    public init(x: Float = 0, y: Float = 0) {
        self.x = x
        self.y = y
    }
}
