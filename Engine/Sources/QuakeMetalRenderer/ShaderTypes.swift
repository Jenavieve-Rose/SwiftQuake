// SPDX-License-Identifier: GPL-2.0-or-later
// Records the GPU reads. Each mirrors a struct of the same name in `ShaderSource.declarations`; only
// SIMD4, SIMD2, 32-bit scalars and float4x4 are used, so Swift and MSL agree on size and alignment, and
// the layout test checks every offset.
import simd

/// A world or brush-model vertex: its position, its texture position in mip-0 texels and its face.
struct WorldVertex: Sendable, Equatable {
    var position: SIMD4<Float>
    var texel: SIMD2<Float>
    var face: UInt32
    var padding: UInt32 = 0
}

/// What a brush face needs to be textured and lit, fixed for the life of the level.
struct FaceRecord: Sendable, Equatable {
    /// The face's plane: normal and distance, as stored (not flipped for back-side faces).
    var plane: SIMD4<Float>
    var sAxis: SIMD4<Float>
    var tAxis: SIMD4<Float>
    /// Texture-space corner of the lightmap and its extent, in texels.
    var lightGrid: SIMD4<Int32>
    /// Lightmap byte offset (-1 for none), styles in use, `FaceKind` and the base texture.
    var lighting: SIMD4<Int32>
    var styles: SIMD4<UInt32>
}

/// How a face is shaded (`FaceRecord.lighting.z`).
enum FaceKind: Int32 {
    case lit = 0
    case sky = 1
    case turbulent = 2
}

/// What changes about a face from frame to frame: the texture of its animation, its mip level and the
/// dynamic lights that reach it.
struct FaceFrame: Sendable, Equatable {
    var texture: UInt32
    var mipLevel: UInt32
    var lightBits: UInt32
    var padding: UInt32 = 0
}

/// Where a texture's four mip levels start in the model's texel buffer, and its full size.
struct TextureRecord: Sendable, Equatable {
    var mipOffsets: SIMD4<UInt32>
    var size: SIMD2<UInt32>
    var padding: SIMD2<UInt32> = .zero
}

/// A dynamic light: origin and radius, then the light it adds outside the radius.
struct LightRecord: Sendable, Equatable {
    var originRadius: SIMD4<Float>
    var minimumLight: SIMD4<Float>
}

/// Everything the scene's shaders share for one frame.
struct SceneUniforms: Sendable {
    var worldToClip: simd_float4x4
    var eye: SIMD4<Float>
    var forward: SIMD4<Float>
    var right: SIMD4<Float>
    var up: SIMD4<Float>
    /// Sky scroll in texels, the sky's span (`max(width, height)` of the view in screen pixels), then
    /// screen pixels per render pixel across and down.
    var sky: SIMD4<Float>
    /// The view rectangle in render pixels: x, y, width, height.
    var viewRect: SIMD4<Float>
    /// Dynamic light count, turbulence phase, ambient light, and 1 when the world has lighting.
    var settings: SIMD4<Int32>
}

/// One brush model draw: its transform and the object kind its faces report.
struct DrawUniforms: Sendable {
    var modelToClip: simd_float4x4
    /// Object ID base (kind in the top byte), then the first face of the model, whose `FaceFrame` comes first.
    var identity: SIMD4<UInt32>
}

/// An alias model or sprite vertex in model space, with its skin position and light.
struct ModelVertex: Sendable, Equatable {
    var position: SIMD4<Float>
    var skin: SIMD2<Float>
    var light: Float
    var padding: Float = 0
}

/// One alias model or sprite draw.
struct ModelUniforms: Sendable {
    var modelToClip: simd_float4x4
    /// Skin width and height, `ModelSkinFlags`, and the player's colours plus one (0 for none).
    var skin: SIMD4<UInt32>
    /// Object ID; the rest is unused.
    var identity: SIMD4<UInt32>
}

/// How a model's skin is read (`ModelUniforms.skin.z`).
struct ModelSkinFlags: OptionSet, Sendable {
    let rawValue: UInt32
    /// Index 255 is transparent (sprites).
    static let masked = ModelSkinFlags(rawValue: 1)
    /// Shaded through the colormap by the vertex light (alias models).
    static let lit = ModelSkinFlags(rawValue: 2)
}

/// A particle square already placed on screen: centre x and y in render pixels, depth and side length;
/// then its palette index and object ID.
struct ScreenPoint: Sendable, Equatable {
    var placement: SIMD4<Float>
    var color: SIMD4<UInt32>
}

/// The screen passes' view of the frame: the 3D view, the render size and the underwater warp.
struct ScreenUniforms: Sendable {
    /// The view rectangle in render pixels.
    var viewRect: SIMD4<Int32>
    /// Render width and height, then the 2D layer's width and height (320 by 200).
    var renderSize: SIMD4<Int32>
    /// 1 when the view is warped, the ripple phase, then the view rectangle's width and height in screen
    /// pixels.
    var warp: SIMD4<Int32>
}

/// A calibration panel corner: world position, then palette index and object ID.
struct CalibrationVertex: Sendable, Equatable {
    var position: SIMD4<Float>
    var identity: SIMD4<UInt32>
}
