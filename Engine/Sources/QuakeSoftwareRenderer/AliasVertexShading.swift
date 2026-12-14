// SPDX-License-Identifier: GPL-2.0-or-later
// Model shading follows id Software's WinQuake r_alias.c (R_AliasSetupLighting, R_AliasTransformFinalVert).
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// How an alias model's vertices are lit: an ambient level, a shading strength and a fixed light direction in
/// the model's own axes.
///
/// Light values are colormap rows times 256: bright is low.
///
/// A model is lit by one light that always comes from the same direction in the world, so each vertex's
/// light depends only on its normal and the model's angles. ``init(lighting:angles:)`` turns a model's
/// ``AliasLighting`` and angles into this form once for each draw, and ``light(normalIndex:)`` then lights
/// each vertex. A vertex that faces away from the light gets only the ambient level; one that faces it
/// gets brighter (a lower value) in proportion to how directly it faces it. The Metal renderer shares this
/// type to light its alias vertices the same way.
///
/// ```swift
/// let shading = AliasVertexShading(lighting: lighting, angles: angles)
/// let light = shading.light(normalIndex: normalIndex)
/// ```
package struct AliasVertexShading: Sendable {
    /// `LIGHT_MIN`, so no vertex needs clamping at the dark end.
    static let minimumLight: Int32 = 5

    /// `VID_CBITS` and `VID_GRADES`: the colormap's 64 light rows.
    ///
    /// Shifting a light level of 0 to 255 left by it, as the initializer does, gives a colormap row times
    /// 256 at four levels to a row.
    static let colormapShift: Int32 = 6

    /// The number of rows in the colormap, which scales the model's shading strength.
    static let colormapRows: Float = 64

    /// The light every vertex gets, as a colormap row times 256 (`r_ambientlight`).
    ///
    /// A lower value is brighter.
    package let ambient: Int32

    /// The strength of the shading, on the same scale as ``ambient`` (`r_shadelight`).
    package let shade: Float

    /// The direction of the light in the model's own axes (`r_plightvec`).
    package let lightVector: SIMD3<Float>

    /// Creates the shading for a model from its light and orientation.
    ///
    /// This follows WinQuake's `R_AliasSetupLighting` (`r_alias.c`). The ambient level is raised to at
    /// least `LIGHT_MIN`, then flipped from the lightmap's scale, where larger is brighter, to the
    /// colormap's, where lower is brighter. That flip is how it guarantees no vertex needs clamping later.
    /// The light direction is fixed in the world, and is turned into the model's axes by `angles`.
    ///
    /// ```swift
    /// let shading = AliasVertexShading(lighting: lighting, angles: pose.angles)
    /// ```
    ///
    /// - Parameters:
    ///   - lighting: The model's ambient and shade light, on the lightmap's scale.
    ///   - angles: The model's pitch, yaw and roll, in degrees.
    package init(lighting: AliasLighting, angles: SIMD3<Float>) {
        var level = max(lighting.ambient, Self.minimumLight)
        level = (255 - level) << Self.colormapShift
        ambient = max(level, Self.minimumLight)
        shade = max(Float(lighting.shade), 0) * Self.colormapRows
        let axes = AngleMath.axes(of: SIMD3(-angles.x, angles.y, angles.z))
        let light = SIMD3<Float>(-1, 0, 0)
        lightVector = SIMD3(CMath.dot(light, axes.forward), -CMath.dot(light, axes.right), CMath.dot(light, axes.up))
    }

    /// Returns the light of a vertex whose normal is entry `normalIndex` of the 162-entry normal table.
    ///
    /// ```swift
    /// let light = shading.light(normalIndex: normalIndex)
    /// ```
    ///
    /// - Parameter normalIndex: The vertex's index into ``VertexNormals``' table of normals.
    /// - Returns: The vertex's light as a colormap row times 256: lower is brighter.
    package func light(normalIndex: UInt8) -> Int32 {
        Self.light(
            normal: VertexNormals.table[Int(normalIndex)], ambient: ambient, shade: shade, lightVector: lightVector)
    }

    /// Returns the light of a vertex from its normal, by Lambert shading against the light direction.
    ///
    /// The cosine of the angle between `normal` and `lightVector` is negative when the vertex faces the
    /// light. Only then is `shade` times the cosine added, which lowers the value and so brightens the
    /// vertex; the result isn't allowed below 0. A vertex that faces away keeps `ambient`.
    ///
    /// - Parameters:
    ///   - normal: The vertex's unit normal, in the model's own axes.
    ///   - ambient: The light every vertex gets, as a colormap row times 256.
    ///   - shade: The strength of the shading, on the same scale as `ambient`.
    ///   - lightVector: The direction of the light in the model's own axes.
    /// - Returns: The vertex's light as a colormap row times 256: lower is brighter.
    @inline(__always)
    static func light(normal: SIMD3<Float>, ambient: Int32, shade: Float, lightVector: SIMD3<Float>) -> Int32 {
        let cosine = CMath.dot(normal, lightVector)
        var light = ambient
        if cosine < 0 {
            light &+= Int32(saturating: shade * cosine)
            if light < 0 { light = 0 }
        }
        return light
    }
}
