// SPDX-License-Identifier: GPL-2.0-or-later
// Model shading follows id Software's WinQuake r_alias.c (R_AliasSetupLighting, R_AliasTransformFinalVert).
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// How an alias model's vertices are lit: an ambient level, a shading strength and a fixed light direction in
/// the model's own axes. Light values are colormap rows times 256: bright is low.
package struct AliasVertexShading: Sendable {
    /// `LIGHT_MIN`, so no vertex needs clamping at the dark end.
    static let minimumLight: Int32 = 5
    /// `VID_CBITS` and `VID_GRADES`: the colormap's 64 light rows.
    static let colormapShift: Int32 = 6
    static let colormapRows: Float = 64

    /// `r_ambientlight`.
    package let ambient: Int32
    /// `r_shadelight`.
    package let shade: Float
    /// `r_plightvec`.
    package let lightVector: SIMD3<Float>

    /// R_AliasSetupLighting: ambient and shading clamped so no vertex needs clamping later.
    package init(lighting: AliasLighting, angles: SIMD3<Float>) {
        var level = max(lighting.ambient, Self.minimumLight)
        level = (255 - level) << Self.colormapShift
        ambient = max(level, Self.minimumLight)
        shade = max(Float(lighting.shade), 0) * Self.colormapRows
        let axes = AngleMath.axes(of: SIMD3(-angles.x, angles.y, angles.z))
        let light = SIMD3<Float>(-1, 0, 0)
        lightVector = SIMD3(CMath.dot(light, axes.forward), -CMath.dot(light, axes.right), CMath.dot(light, axes.up))
    }

    /// The light of a vertex with the given normal from the 162-entry table.
    package func light(normalIndex: UInt8) -> Int32 {
        Self.light(
            normal: VertexNormals.table[Int(normalIndex)], ambient: ambient, shade: shade, lightVector: lightVector)
    }

    /// Lambert shading against the fixed light direction; only the dark side is shaded.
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
