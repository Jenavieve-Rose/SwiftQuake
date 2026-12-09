// SPDX-License-Identifier: GPL-2.0-or-later
import simd

/// The size, alignment and field offsets of every record Swift hands the GPU, and an MSL kernel that
/// reports the same numbers from the shader compiler's side, so a test can prove the two agree.
package struct ShaderLayout: Sendable, Equatable {
    package let name: String
    package let size: Int
    package let alignment: Int
    package let fields: [String]
    package let offsets: [Int]

    init<Record>(_ type: Record.Type, _ name: String, fields: KeyValuePairs<String, PartialKeyPath<Record>>) {
        self.name = name
        size = MemoryLayout<Record>.size
        alignment = MemoryLayout<Record>.alignment
        self.fields = fields.map(\.key)
        offsets = fields.map { MemoryLayout<Record>.offset(of: $0.value) ?? -1 }
    }

    /// How many numbers the probe writes for this record: size, alignment, then one offset per field.
    package var valueCount: Int { 2 + fields.count }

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
            fields: ["texture": \.texture, "mipLevel": \.mipLevel, "lightBits": \.lightBits, "padding": \.padding]),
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

    /// `layoutProbe`: writes each record's size, alignment and field offsets, in the order of `records`.
    static var probeSource: String {
        var lines = ["kernel void layoutProbe(device uint *values [[buffer(0)]]) {", "    uint next = 0;"]
        for record in records {
            lines.append("    values[next++] = sizeof(\(record.name));")
            lines.append("    values[next++] = alignof(\(record.name));")
            for field in record.fields {
                lines.append("    values[next++] = __builtin_offsetof(\(record.name), \(field));")
            }
        }
        lines.append("}")
        return lines.joined(separator: "\n")
    }
}

extension ShaderSource {
    static var layoutProbe: String { ShaderLayout.probeSource }
}
