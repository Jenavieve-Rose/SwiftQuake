// SPDX-License-Identifier: GPL-2.0-or-later
// Vertex records and clip flags follow id Software's WinQuake r_shared.h (finalvert_t, auxvert_t, ALIAS_*_CLIP)
// and r_alias.c (aliastransform, the per-model lighting globals).
import QuakeAssets
import QuakeFoundation

/// The sides of the view an alias model's vertex lies beyond, and its skin-seam marker (`ALIAS_*`).
///
/// The renderer sets the clip flags when it projects a vertex on the clipped path. A triangle whose
/// three vertices share a clip flag is off the screen and is skipped. A triangle with no clip flag at
/// all is drawn as it is. Any other triangle is clipped against each side its vertices name.
///
/// ``onSeam`` isn't a clip flag. It comes from the model file and stays with the vertex.
///
/// ```swift
/// let shared = first.flags.intersection(second.flags).intersection(third.flags)
/// if !shared.intersection(.anySide).isEmpty { continue }
/// ```
struct AliasClipFlags: OptionSet, Sendable {
    /// The flags as one number, with the bit values of WinQuake's `ALIAS_*` constants.
    let rawValue: UInt32

    /// The vertex is left of the view rectangle (`ALIAS_LEFT_CLIP`).
    static let left = AliasClipFlags(rawValue: 0x01)

    /// The vertex is above the view rectangle (`ALIAS_TOP_CLIP`).
    static let top = AliasClipFlags(rawValue: 0x02)

    /// The vertex is right of the view rectangle (`ALIAS_RIGHT_CLIP`).
    static let right = AliasClipFlags(rawValue: 0x04)

    /// The vertex is below the view rectangle (`ALIAS_BOTTOM_CLIP`).
    static let bottom = AliasClipFlags(rawValue: 0x08)

    /// The vertex is nearer than the near clip plane, so it has no screen position (`ALIAS_Z_CLIP`).
    static let near = AliasClipFlags(rawValue: 0x10)

    /// The vertex sits on the skin seam, so back-facing triangles shift its `s` by half the skin
    /// (`ALIAS_ONSEAM`).
    static let onSeam = AliasClipFlags(rawValue: 0x20)

    /// The four sides of the view rectangle.
    static let screenSides: AliasClipFlags = [.left, .top, .right, .bottom]

    /// Every clip flag: the four sides of the view rectangle and the near plane.
    static let anySide: AliasClipFlags = [.left, .top, .right, .bottom, .near]
}

/// A vertex of an alias model as the rasterizer draws it (`finalvert_t`).
///
/// The renderer makes one for each vertex of a model's pose, each time it draws the model, and the
/// triangle clipper makes more where a triangle crosses the edge of the view. ``AliasRasterizer``
/// interpolates every member but ``flags`` across a triangle.
///
/// ```swift
/// let corner = FinalVertex(x: 10, y: 10, s: 0, t: 0, light: 0, depth: 500 << 16, flags: [])
/// ```
struct FinalVertex: Sendable {
    /// The vertex's column on the screen, in pixels.
    var x: Int32 = 0

    /// The vertex's row on the screen, in pixels.
    var y: Int32 = 0

    /// The vertex's position across the skin, in texels as 16.16 fixed point.
    var s: Int32 = 0

    /// The vertex's position down the skin, in texels as 16.16 fixed point.
    var t: Int32 = 0

    /// The vertex's light: a colormap row times 256, with a fraction in the low 8 bits.
    ///
    /// A lower value is brighter.
    var light: Int32 = 0

    /// The vertex's inverse depth, with the depth buffer's value in the high 16 bits.
    ///
    /// A larger value is nearer.
    var depth: Int32 = 0

    /// The sides of the view the vertex lies beyond, and whether it is on the skin seam.
    var flags: AliasClipFlags = []
}

/// A 3 by 4 affine transform stored as rows (`float [3][4]`).
///
/// Each row holds the three numbers that multiply a point's `x`, `y` and `z`, then the number to add
/// in `w`. ``SoftwareRenderer/apply(_:to:)`` takes a point through the transform, and
/// ``SoftwareRenderer/concatenate(_:_:)`` joins two.
typealias AffineRows = [3 of SIMD4<Float>]

/// The light a model is drawn in, before it is turned into colormap rows (`alight_t`).
///
/// ``SoftwareRenderer/modelLighting(lightLevel:origin:lights:time:isViewModel:)`` works it out for
/// each model from the level's light below the model and the dynamic lights near it, as WinQuake's
/// `R_DrawEntitiesOnList` and `R_DrawViewModel` do. Both members are on the lightmap's scale, where a
/// larger value is brighter. ``AliasVertexShading`` turns them into colormap rows.
///
/// ```swift
/// let lighting = SoftwareRenderer.modelLighting(
///     lightLevel: sampler.level(at: pose.origin), origin: pose.origin, lights: frame.lights, time: time,
///     isViewModel: false)
/// let shading = AliasVertexShading(lighting: lighting, angles: pose.angles)
/// ```
package struct AliasLighting: Sendable, Equatable {
    /// The light every vertex of the model gets (`ambientlight`).
    package var ambient: Int32

    /// The most light added to a vertex that faces the model's light direction (`shadelight`).
    package var shade: Int32

    /// Creates the lighting for one model.
    ///
    /// - Parameters:
    ///   - ambient: The light every vertex gets.
    ///   - shade: The most light added to a vertex that faces the light direction.
    package init(ambient: Int32, shade: Int32) {
        self.ambient = ambient
        self.shade = shade
    }
}

/// The values one draw of an alias model shares between setup, clipping and rasterizing.
///
/// ``SoftwareRenderer/drawAliasModel(_:pose:lighting:acceptance:isViewModel:)`` fills one in for each
/// model it draws, as WinQuake's `R_AliasDrawModel` sets its globals (`r_alias.c`). The vertex code
/// reads ``transform``, the lighting members and ``inverseDepthScale`` to make each ``FinalVertex``.
/// The rasterizer reads ``skin``, ``skinWidth``, ``seamAdjust`` and ``colormap`` to draw the pixels.
///
/// ```swift
/// var setup = AliasDrawSetup()
/// setup.skin = model.skins[skinNumber].element(clientTime: time, syncBase: entity.syncBase)
/// setup.skinWidth = Int32(model.skinWidth)
/// setup.seamAdjust = (Int32(model.skinWidth) >> 1) << 16
/// setup.colormap = colormap(forEntity: entity, isViewModel: isViewModel)
/// ```
struct AliasDrawSetup: Sendable {
    /// The skin's palette indices, ``skinWidth`` bytes for each row.
    var skin: [UInt8] = []

    /// The skin's width in texels.
    var skinWidth: Int32 = 0

    /// Half the skin's width in 16.16 fixed point, added to the `s` of seam vertices of back-facing
    /// triangles.
    var seamAdjust: Int32 = 0

    /// The 64 light levels of 256 entries the skin is shaded through: the colormap, or a player's
    /// colour translation of it.
    var colormap: [UInt8] = []

    /// The light every vertex gets, as a colormap row times 256 (`r_ambientlight`).
    ///
    /// A lower value is brighter.
    var ambient: Int32 = 0

    /// The strength of the shading, on the same scale as ``ambient`` (`r_shadelight`).
    var shade: Float = 0

    /// The light direction in the model's own axes (`r_plightvec`).
    var lightVector = SIMD3<Float>.zero

    /// The number that turns 1/z into a vertex's ``FinalVertex/depth`` on the clipped path (`ziscale`).
    ///
    /// It is three times larger for the view weapon, so the weapon's depth reads as three times nearer.
    /// The unclipped path doesn't use it, because ``transform`` already has the scale in it.
    var inverseDepthScale: Float = 0

    /// A Boolean value that indicates whether the model is drawn by recursive subdivision instead of
    /// by spans (`r_affinetridesc.drawtype`).
    ///
    /// The renderer sets it for a model that needs no clipping and is far enough away.
    var subdivides = false

    /// The transform from the model file's packed vertex positions to view space.
    ///
    /// On the unclipped path the rows are scaled as well, so that dividing by the result's `z` gives
    /// screen pixels in `x` and `y` and the inverse depth needs no further scaling.
    var transform: AffineRows = .init(repeating: .zero)
}

/// The working buffers of the alias path, allocated once (`finalverts`, `auxverts`, `r_aclip.c`'s `fv`
/// and `av`).
///
/// The renderer keeps one of these for its lifetime. Each model's draw overwrites ``setup`` and as many
/// entries of ``finalVertices`` and ``viewVertices`` as the model has vertices. The clipper uses
/// ``clipPolygons`` and ``clipViewVertices`` for one triangle at a time.
///
/// ```swift
/// aliasState.setup = setup
/// aliasState.rasterizer.drawSpans(
///     first, second, third, facesFront: facesFront, setup: aliasState.setup, into: &bandDraws)
/// ```
struct AliasDrawState {
    /// The setup of the model being drawn.
    var setup = AliasDrawSetup()

    /// The model's projected vertices, indexed as the model's triangles index them.
    var finalVertices: [FinalVertex]

    /// The model's vertices in view space, which the clipped path keeps for clipping against the near
    /// plane.
    var viewVertices: [SIMD3<Float>]

    /// The two polygons the triangle clipper writes in turn: each clip reads one and writes the other.
    var clipPolygons: [2 of [8 of FinalVertex]] = .init(repeating: .init(repeating: FinalVertex()))

    /// The view-space corners of the triangle being clipped, which the near-plane clip reads.
    var clipViewVertices: [8 of SIMD3<Float>] = .init(repeating: .zero)

    /// The rasterizer that draws the model's triangles.
    var rasterizer = AliasRasterizer()

    /// Creates buffers large enough for the largest model the loader accepts.
    init() {
        finalVertices = Array(repeating: FinalVertex(), count: AliasModel.maximumVertexCount)
        viewVertices = Array(repeating: .zero, count: AliasModel.maximumVertexCount)
    }
}

extension AnimationSequence {
    /// Returns the item showing at the client's time for an entity with the given sync offset.
    ///
    /// The time is worked out in single precision, as WinQuake's `R_AliasSetupSkin`,
    /// `R_AliasSetupFrame` and `R_GetSpriteframe` do. The last item covers any rounding past the end of
    /// the sequence.
    ///
    /// ```swift
    /// setup.skin = model.skins[skinNumber].element(clientTime: time, syncBase: entity.syncBase)
    /// ```
    ///
    /// - Parameters:
    ///   - clientTime: The client's time, in seconds.
    ///   - syncBase: The entity's offset into the sequence, in seconds, added to `clientTime`.
    /// - Returns: The single item, or the item of the sequence that is showing.
    package func element(clientTime: Double, syncBase: Float) -> Element {
        switch self {
        case .single(let element):
            return element
        case .sequence(let items):
            return items[elementIndex(clientTime: clientTime, syncBase: syncBase)].element
        }
    }

    /// Returns the position of the item that `element(clientTime:syncBase:)` picks.
    ///
    /// The sequence repeats: the time is reduced by whole lengths of the sequence, and the result is the
    /// first item that ends after what is left.
    ///
    /// - Parameters:
    ///   - clientTime: The client's time, in seconds.
    ///   - syncBase: The entity's offset into the sequence, in seconds, added to `clientTime`.
    /// - Returns: The item's index in the sequence, or 0 for a single item.
    package func elementIndex(clientTime: Double, syncBase: Float) -> Int {
        guard case .sequence(let items) = self else { return 0 }
        let full = items[items.count - 1].endTime
        let time = Float(clientTime + Double(syncBase))
        let target = time - Float(Int32(saturating: time / full)) * full
        return items.dropLast().firstIndex(where: { $0.endTime > target }) ?? items.count - 1
    }
}
