// SPDX-License-Identifier: GPL-2.0-or-later
// Records the GPU reads. Each mirrors a struct of the same name in `Shaders/ShaderTypes.h`; only SIMD4,
// SIMD2, 32-bit scalars and float4x4 are used, so Swift and MSL agree on size and alignment, and the layout
// test checks every offset.
import simd

/// A corner of a world or brush-model face, as the world shader reads it.
///
/// `BrushGeometry` makes one vertex for each corner of each face when a level loads. Vertices aren't
/// shared between faces, because every vertex names the face it belongs to: the fragment shader uses
/// that number to find the face's ``FaceRecord`` and ``FaceFrame``.
///
/// ```swift
/// let position = SIMD4(point, 1)
/// let texel = SIMD2(dot(position, info.sAxis), dot(position, info.tAxis))
/// vertices.append(WorldVertex(position: position, texel: texel, face: UInt32(face)))
/// ```
struct WorldVertex: Sendable, Equatable {
    /// The corner's position in the model's own space, with 1 in `w`.
    var position: SIMD4<Float>

    /// The corner's position on the face's texture, in texels of the largest mip level.
    ///
    /// The value isn't wrapped to the texture's size. The shader interpolates it across the face, then
    /// scales it down to the mip level that ``FaceFrame/mipLevel`` selects.
    var texel: SIMD2<Float>

    /// The index of the face in the model's array of ``FaceRecord`` values.
    var face: UInt32

    /// Unused space that rounds the record up to the size the shader compiler gives it.
    var padding: UInt32 = 0
}

/// The unchanging facts the world shader needs to texture and light one brush face.
///
/// `BrushGeometry` builds one record for every face of a brush model when a level loads, and the
/// renderer uploads them once. What changes from frame to frame is in ``FaceFrame`` instead.
///
/// Each field packs related values into one vector, so that Swift and the Metal Shading Language lay
/// the record out identically:
///
/// - ``plane``: The normal in `xyz` and the distance in `w`.
/// - ``sAxis`` and ``tAxis``: A texture axis in `xyz` and its offset in `w`.
/// - ``lightGrid``: The lightmap's corner in `xy` and its extent in `zw`, in texels.
/// - ``lighting``: The lightmap's byte offset, the number of styles, the ``FaceKind`` and the texture.
/// - ``styles``: The light style of each of the face's four lightmaps.
///
/// ```swift
/// let record = FaceRecord(
///     plane: SIMD4(plane.normal, plane.distance),
///     sAxis: info.sAxis,
///     tAxis: info.tAxis,
///     lightGrid: SIMD4(lowHalf: surface.textureMinimum, highHalf: surface.extents),
///     lighting: SIMD4(lightmapOffset, styleCount, FaceKind.lit.rawValue, textureIndex),
///     styles: SIMD4(0, 255, 255, 255))
/// ```
struct FaceRecord: Sendable, Equatable {
    /// The plane the face lies in: its normal in `xyz` and its distance from the origin in `w`.
    ///
    /// The plane is stored as the map has it. It isn't flipped for a face that looks out of the plane's
    /// back side, because dynamic lights measure their distance from the plane and not from the face.
    var plane: SIMD4<Float>

    /// The texture's horizontal axis in `xyz`, and the offset to add along it in `w`.
    ///
    /// The dot product of a position (with 1 in `w`) and this vector is the position's horizontal
    /// texel, which WinQuake calls `s`.
    var sAxis: SIMD4<Float>

    /// The texture's vertical axis in `xyz`, and the offset to add along it in `w`.
    ///
    /// The dot product of a position (with 1 in `w`) and this vector is the position's vertical texel,
    /// which WinQuake calls `t`.
    var tAxis: SIMD4<Float>

    /// The texel where the face's lightmap starts in `xy`, and how far it extends in `zw`.
    ///
    /// Both are in texels of the largest mip level and are multiples of 16, because the lightmap has
    /// one sample every 16 texels. A face that is `extent` texels wide has `extent / 16 + 1` samples
    /// across.
    var lightGrid: SIMD4<Int32>

    /// Where the face's light comes from, and how the face is shaded.
    ///
    /// - `x`: The byte offset of the face's first lightmap in the level's lighting, or -1 when the
    ///   face has none.
    /// - `y`: How many of the four ``styles`` the face uses.
    /// - `z`: The raw value of the face's ``FaceKind``.
    /// - `w`: The index of the face's first texture, before any animation, in the model's array of
    ///   ``TextureRecord`` values.
    var lighting: SIMD4<Int32>

    /// The light style that scales each of the face's lightmaps.
    ///
    /// A face has up to four lightmaps, one after another in the level's lighting. Each is scaled by
    /// the current value of its style before they are added together. The shader ignores a style of 64
    /// or more, and 255 marks a lightmap the face doesn't have.
    var styles: SIMD4<UInt32>
}

/// The ways the world shader can shade a face.
///
/// A face's kind is stored as a raw value in the `z` component of ``FaceRecord/lighting``.
enum FaceKind: Int32 {
    /// An ordinary wall, floor or ceiling: textured, then shaded by its lightmaps and dynamic lights.
    case lit = 0

    /// A sky face, drawn as two scrolling cloud layers that ignore the face's own texture position.
    case sky = 1

    /// A water, slime, lava or teleporter face: unlit, with a texture that ripples over time.
    case turbulent = 2
}

/// The facts about a brush face that change from frame to frame.
///
/// `FramePlan` writes one record for every face of every brush model it draws, each frame. A draw's
/// records are in face order, starting with the model's first face (see ``DrawUniforms/identity``). The
/// facts that never change are in ``FaceRecord``.
///
/// ```swift
/// states[face - range.lowerBound] = FaceFrame(
///     texture: UInt32(texture), mipLevel: UInt32(mip), lights: marks?.bits[face] ?? 0)
/// ```
struct FaceFrame: Sendable, Equatable {
    /// The index of the texture the face shows this frame, in the model's array of ``TextureRecord``
    /// values.
    ///
    /// An animated texture changes this value over time. A texture with an alternate set changes it
    /// when the entity's frame changes.
    var texture: UInt32

    /// The mip level the face is drawn at, from 0 for the largest to 3 for the smallest.
    ///
    /// The renderer chooses one level for the whole face from its distance, as WinQuake's surface
    /// cache does, instead of letting the GPU choose a level for each pixel.
    var mipLevel: UInt32

    /// Which of the frame's first 32 dynamic lights reach the face: bit `n` is set when light `n` does.
    ///
    /// Light `n` is the `n`th ``LightRecord`` of the frame.
    var lightBits: UInt32

    /// Which of the next 32 dynamic lights reach the face: bit `n` is set when light `n + 32` does.
    ///
    /// Only the extended profile has this many lights, so it is 0 under the classic one.
    var highLightBits: UInt32

    /// Creates a face's record for one frame.
    ///
    /// - Parameters:
    ///   - texture: The index of the texture the face shows.
    ///   - mipLevel: The mip level the face is drawn at, from 0 for the largest to 3 for the smallest.
    ///   - lights: The dynamic lights that reach the face, one bit for each, as ``DynamicLightMarks/bits``
    ///     holds them.
    init(texture: UInt32, mipLevel: UInt32, lights: UInt64) {
        self.texture = texture
        self.mipLevel = mipLevel
        lightBits = UInt32(truncatingIfNeeded: lights)
        highLightBits = UInt32(truncatingIfNeeded: lights >> 32)
    }
}

/// The place of a texture's pixels in a brush model's texel buffer.
///
/// All the textures of a brush model are packed into one buffer of palette indices, each texture's
/// four mip levels one after another. This record tells the shader where to find them.
///
/// ```swift
/// let record = TextureRecord(
///     mipOffsets: offsets, size: SIMD2(UInt32(texture.width), UInt32(texture.height)))
/// ```
struct TextureRecord: Sendable, Equatable {
    /// The byte offset of each mip level in the texel buffer, from the largest level in `x` to the
    /// smallest in `w`.
    var mipOffsets: SIMD4<UInt32>

    /// The width and height of the largest mip level, in texels.
    ///
    /// Each smaller level has half the width and half the height of the one before it.
    var size: SIMD2<UInt32>

    /// Unused space that rounds the record up to the size the shader compiler gives it.
    var padding: SIMD2<UInt32> = .zero
}

/// A dynamic light, such as a muzzle flash, an explosion or a glowing missile.
///
/// `FramePlan` writes the frame's lights in order. A face's ``FaceFrame/lightBits`` and
/// ``FaceFrame/highLightBits`` name the lights that reach it by their position in that order.
///
/// ```swift
/// let record = LightRecord(
///     originRadius: SIMD4(light.origin, light.radius),
///     minimumLight: SIMD4(light.minimumLight, 0, 0, 0))
/// ```
struct LightRecord: Sendable, Equatable {
    /// The light's position in the world in `xyz`, and its radius in `w`.
    var originRadius: SIMD4<Float>

    /// The light's cut-off, in `x`.
    ///
    /// The other components are unused. The light adds nothing to a lightmap sample that is nearer than this
    /// to the edge of the light's reach, as in WinQuake's `R_AddDynamicLights`.
    var minimumLight: SIMD4<Float>
}

/// The values every scene shader shares for one frame.
///
/// `FramePlan` writes one of these each frame. The world, particle and calibration shaders read it.
///
/// The last four fields pack unrelated numbers into vectors, so that Swift and the Metal Shading
/// Language lay the record out identically:
///
/// - ``sky``: The sky's scroll, the sky's span, then the screen pixels in a render pixel.
/// - ``viewRect``: The view rectangle's `x`, `y`, width and height.
/// - ``settings``: The light count, the turbulence phase, the ambient light and a lighting flag.
struct SceneUniforms: Sendable {
    /// The matrix that takes a position in the world to clip space.
    var worldToClip: simd_float4x4

    /// The camera's position in the world, with 1 in `w`.
    var eye: SIMD4<Float>

    /// The direction the camera looks in, with 0 in `w`.
    var forward: SIMD4<Float>

    /// The direction to the camera's right, with 0 in `w`.
    var right: SIMD4<Float>

    /// The direction above the camera, with 0 in `w`.
    var up: SIMD4<Float>

    /// What the sky shader needs to place the clouds.
    ///
    /// - `x`: How far the clouds have scrolled, in texels.
    /// - `y`: The sky's span: the larger of the view's width and height, in screen pixels.
    /// - `z`: The number of screen pixels in a render pixel, across.
    /// - `w`: The number of screen pixels in a render pixel, down.
    ///
    /// A screen pixel is a pixel of WinQuake's 320 by 200 screen. A sharper render has several render
    /// pixels in each one.
    var sky: SIMD4<Float>

    /// The rectangle the 3D view is drawn in, in render pixels: `x`, `y`, width and height.
    var viewRect: SIMD4<Float>

    /// Whole-number settings for the frame.
    ///
    /// - `x`: The number of dynamic lights.
    /// - `y`: The phase of the turbulence ripple.
    /// - `z`: The ambient light added to every lightmap sample.
    /// - `w`: 1 when the level has lighting, or 0 when it has none and every face is drawn fully
    ///   bright.
    var settings: SIMD4<Int32>
}

/// The values the world shader needs for one draw of a brush model.
///
/// ```swift
/// let draw = DrawUniforms(
///     modelToClip: worldToClip * modelToWorld,
///     identity: SIMD4(ObjectID(kind, 0).rawValue, UInt32(range.lowerBound), 0, 0))
/// ```
struct DrawUniforms: Sendable {
    /// The matrix that takes a position in the model's space to clip space.
    var modelToClip: simd_float4x4

    /// What the draw's pixels report, and where the draw's faces start.
    ///
    /// - `x`: The base of the object ID, with the kind of object in the top byte. The shader adds the
    ///   face's index to it.
    /// - `y`: The index of the model's first face. The draw's first ``FaceFrame`` belongs to that face.
    /// - `z` and `w`: Unused.
    var identity: SIMD4<UInt32>
}

/// A corner of an alias model's triangle or of a sprite, as the model shaders read it.
///
/// `FramePlan` writes a model's vertices every frame, because an alias model's pose and light change
/// from frame to frame.
///
/// ```swift
/// let corner = ModelVertex(position: SIMD4(origin + top + left, 1), skin: SIMD2(0, 0), light: 0)
/// ```
struct ModelVertex: Sendable, Equatable {
    /// The corner's position in the model's own space, with 1 in `w`.
    var position: SIMD4<Float>

    /// The corner's position on the skin, in texels.
    var skin: SIMD2<Float>

    /// The corner's shade, as an offset into the colormap: the colormap row times 256.
    ///
    /// A lower value is brighter. Sprites aren't lit and leave this at 0.
    var light: Float

    /// Unused space that rounds the record up to the size the shader compiler gives it.
    var padding: Float = 0
}

/// The values the model shaders need for one draw of an alias model or a sprite.
///
/// ```swift
/// let uniforms = ModelUniforms(
///     modelToClip: worldToClip * modelToWorld,
///     skin: SIMD4(UInt32(model.skinWidth), UInt32(model.skinHeight), ModelSkinFlags.lit.rawValue, 0),
///     identity: SIMD4(object.rawValue, 0, 0, 0))
/// ```
struct ModelUniforms: Sendable {
    /// The matrix that takes a position in the model's space to clip space.
    var modelToClip: simd_float4x4

    /// The skin's size, how it is read, and the player's colours.
    ///
    /// - `x`: The skin's width in texels.
    /// - `y`: The skin's height in texels.
    /// - `z`: The raw value of the draw's ``ModelSkinFlags``.
    /// - `w`: The player's shirt and trouser colours plus 1, or 0 for a model that keeps the skin's own
    ///   colours.
    var skin: SIMD4<UInt32>

    /// The object ID every pixel of the draw reports, in `x`.
    ///
    /// The other components are unused.
    var identity: SIMD4<UInt32>
}

/// The ways a model's skin can be read.
///
/// The flags are stored as a raw value in the `z` component of ``ModelUniforms/skin``.
struct ModelSkinFlags: OptionSet, Sendable {
    /// The flags as the number the shader reads.
    let rawValue: UInt32

    /// Palette index 255 is see-through, as it is for sprites.
    static let masked = ModelSkinFlags(rawValue: 1)

    /// The skin is shaded through the colormap by the light of each vertex, as it is for alias models.
    static let lit = ModelSkinFlags(rawValue: 2)
}

/// A particle, already placed on the screen as a square.
///
/// The CPU projects every particle, as WinQuake's `D_DrawParticle` does, so that a particle covers
/// exactly the pixels it covers in the software renderer. The shader only maps the square into clip
/// space.
///
/// ```swift
/// let point = ScreenPoint(
///     placement: SIMD4(centre.x, centre.y, depth, size),
///     color: SIMD4(UInt32(paletteIndex), ObjectID(.particle, number).rawValue, 0, 0))
/// ```
struct ScreenPoint: Sendable, Equatable {
    /// Where the square is and how large it is.
    ///
    /// - `x` and `y`: The square's centre, in render pixels.
    /// - `z`: The square's depth in clip space.
    /// - `w`: The length of the square's side, in render pixels.
    var placement: SIMD4<Float>

    /// The square's palette index in `x` and its object ID in `y`.
    ///
    /// The other components are unused.
    var color: SIMD4<UInt32>
}

/// The values the screen passes need to compose a frame: the 3D view, the render size and the
/// underwater warp.
///
/// The compose pass lays the 2D layer (the status bar, console and menus) over the 3D view. When the
/// camera is underwater, it also bends the view, as WinQuake's `D_WarpScreen` does.
struct ScreenUniforms: Sendable {
    /// The rectangle the 3D view is drawn in, in render pixels: `x`, `y`, width and height.
    var viewRect: SIMD4<Int32>

    /// The size of the render in `xy` and of the 2D layer in `zw`, each as a width and a height in
    /// pixels.
    ///
    /// The 2D layer is 320 by 200 unless the player chose a larger video mode.
    var renderSize: SIMD4<Int32>

    /// How the view is warped underwater.
    ///
    /// - `x`: 1 when the view is warped, or 0 when it is shown as drawn.
    /// - `y`: The phase of the ripple.
    /// - `z`: The view rectangle's width, in screen pixels.
    /// - `w`: The view rectangle's height, in screen pixels.
    var warp: SIMD4<Int32>
}

/// A corner of a calibration panel: a flat rectangle that writes a chosen palette index and object ID.
///
/// Tests draw calibration panels to check what the scene's targets hold and how the screen passes show
/// it, without loading a level.
///
/// ```swift
/// let corner = CalibrationVertex(position: SIMD4(panel.corners[0], 1), identity: SIMD4(index, object, 0, 0))
/// ```
struct CalibrationVertex: Sendable, Equatable {
    /// The corner's position in the world, with 1 in `w`.
    var position: SIMD4<Float>

    /// The panel's palette index in `x` and its object ID in `y`.
    ///
    /// The other components are unused.
    var identity: SIMD4<UInt32>
}
