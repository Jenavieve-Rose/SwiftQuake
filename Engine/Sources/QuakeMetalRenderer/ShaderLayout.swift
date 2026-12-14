// SPDX-License-Identifier: GPL-2.0-or-later
import simd

/// The size, alignment and field offsets of a record Swift hands the GPU, as Swift lays it out.
///
/// The `layoutProbe` kernel (`Shaders/LayoutProbe.metal`) reports the same numbers from the shader
/// compiler's side, for the same records and fields in the same order, so a test can prove the two agree.
///
/// ``records`` lists every record in the order the kernel does. A test runs the kernel and compares each
/// record's numbers with these.
///
/// ```swift
/// for record in ShaderLayout.records {
///     let values = probed[next..<(next + record.valueCount)].map(Int.init)
///     next += record.valueCount
///     #expect(values[0] == record.size)
/// }
/// ```
package struct ShaderLayout: Sendable, Equatable {
    /// The record's name, the same as its Swift and shader type.
    package let name: String

    /// The record's size in bytes.
    package let size: Int

    /// The record's alignment in bytes.
    package let alignment: Int

    /// The names of the fields the probe reports, in the order the kernel reports them.
    package let fields: [String]

    /// The byte offset of each of ``fields``, in the same order; -1 for a field with no offset.
    package let offsets: [Int]

    /// Creates the layout of `type` as Swift sees it.
    ///
    /// - Parameters:
    ///   - type: The record's type.
    ///   - name: The record's name.
    ///   - fields: Each field's name and key path, in the order the shader probe reports them.
    init<Record>(_ type: Record.Type, _ name: String, fields: KeyValuePairs<String, PartialKeyPath<Record>>) {
        self.name = name
        size = MemoryLayout<Record>.size
        alignment = MemoryLayout<Record>.alignment
        self.fields = fields.map(\.key)
        offsets = fields.map { MemoryLayout<Record>.offset(of: $0.value) ?? -1 }
    }

    /// How many numbers the probe writes for this record: size, alignment, then one offset per field.
    package var valueCount: Int { 2 + fields.count }

    /// The layout of every record the GPU reads, in the order `LayoutProbe.metal` reports them.
    package static let records: [ShaderLayout] = [
        ShaderLayout(
            WorldVertex.self, "WorldVertex",
            fields: ["position": \.position, "texel": \.texel, "face": \.face, "padding": \.padding]),
        ShaderLayout(
            FaceRecord.self, "FaceRecord",
            fields: [
                "plane": \.plane, "sAxis": \.sAxis, "tAxis": \.tAxis, "lightGrid": \.lightGrid,
                "lighting": \.lighting, "styles": \.styles,
            ]),
        ShaderLayout(
            FaceFrame.self, "FaceFrame",
            fields: [
                "texture": \.texture, "mipLevel": \.mipLevel, "lightBits": \.lightBits,
                "highLightBits": \.highLightBits,
            ]),
        ShaderLayout(
            TextureRecord.self, "TextureRecord",
            fields: ["mipOffsets": \.mipOffsets, "size": \.size, "padding": \.padding]),
        ShaderLayout(
            LightRecord.self, "LightRecord", fields: ["originRadius": \.originRadius, "minimumLight": \.minimumLight]),
        ShaderLayout(
            SceneUniforms.self, "SceneUniforms",
            fields: [
                "worldToClip": \.worldToClip, "eye": \.eye, "forward": \.forward, "right": \.right, "up": \.up,
                "sky": \.sky, "viewRect": \.viewRect, "settings": \.settings,
            ]),
        ShaderLayout(
            DrawUniforms.self, "DrawUniforms", fields: ["modelToClip": \.modelToClip, "identity": \.identity]),
        ShaderLayout(
            ModelVertex.self, "ModelVertex",
            fields: ["position": \.position, "skin": \.skin, "light": \.light, "padding": \.padding]),
        ShaderLayout(
            ModelUniforms.self, "ModelUniforms",
            fields: ["modelToClip": \.modelToClip, "skin": \.skin, "identity": \.identity]),
        ShaderLayout(ScreenPoint.self, "ScreenPoint", fields: ["placement": \.placement, "color": \.color]),
        ShaderLayout(
            ScreenUniforms.self, "ScreenUniforms",
            fields: ["viewRect": \.viewRect, "renderSize": \.renderSize, "warp": \.warp]),
        ShaderLayout(
            CalibrationVertex.self, "CalibrationVertex", fields: ["position": \.position, "identity": \.identity]),
    ]
}
