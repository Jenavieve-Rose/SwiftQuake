// SPDX-License-Identifier: GPL-2.0-or-later
// Models follow id Software's WinQuake d_polyse.c (affine skins, Gouraud light through the colormap),
// cl_parse.c (CL_NewTranslation), d_sprite.c (D_SpriteDrawSpans: index 255 is clear) and d_part.c
// (D_DrawParticle: a square drawn over equal depth).

extension ShaderSource {
    static let modelShaders = """
        // Skin positions and light step evenly across the screen, as WinQuake's affine triangle drawer does.
        struct ModelVarying {
            float4 position [[position]];
            float2 skin [[center_no_perspective]];
            float light [[center_no_perspective]];
        };

        vertex ModelVarying modelVertex(uint id [[vertex_id]], device const ModelVertex *vertices [[buffer(0)]],
                                        constant ModelUniforms &model [[buffer(1)]]) {
            ModelVertex v = vertices[id];
            return { model.modelToClip * v.position, v.skin, v.light };
        }

        // CL_NewTranslation: the shirt and pants rows take the player's colours; high rows run backwards.
        static uint translated(uint index, uint colorsPlusOne) {
            if (colorsPlusOne == 0) return index;
            uint colors = colorsPlusOne - 1;
            uint shirt = colors & 0xF0u;
            uint pants = (colors & 15u) << 4;
            if (index >= 16 && index < 32) {
                uint offset = index - 16;
                return shirt < 128 ? shirt + offset : shirt + 15 - offset;
            }
            if (index >= 96 && index < 112) {
                uint offset = index - 96;
                return pants < 128 ? pants + offset : pants + 15 - offset;
            }
            return index;
        }

        static uint skinIndex(float2 skin, uint4 info, device const uchar *texels) {
            int2 texel = clamp(int2(floor(skin)), int2(0), int2(info.xy) - 1);
            return texels[uint(texel.y) * info.x + uint(texel.x)];
        }

        fragment IndexOutput modelFragment(ModelVarying in [[stage_in]], device const uchar *texels [[buffer(0)]],
                                           constant ModelUniforms &model [[buffer(1)]],
                                           device const uchar *colormap [[buffer(6)]]) {
            uint index = skinIndex(in.skin, model.skin, texels);
            uint row = uint(max(in.light, 0.0f)) & 0xFF00u;
            IndexOutput out;
            out.index = colormap[min(row, 63u << 8) + translated(index, model.skin.w)];
            out.object = model.identity.x;
            return out;
        }

        // Sprites are textured with perspective, unlit, and clear where the index is 255.
        struct SpriteVarying {
            float4 position [[position]];
            float2 skin;
        };

        vertex SpriteVarying spriteVertex(uint id [[vertex_id]], device const ModelVertex *vertices [[buffer(0)]],
                                          constant ModelUniforms &model [[buffer(1)]]) {
            ModelVertex v = vertices[id];
            return { model.modelToClip * v.position, v.skin };
        }

        fragment IndexOutput spriteFragment(SpriteVarying in [[stage_in]], device const uchar *texels [[buffer(0)]],
                                            constant ModelUniforms &model [[buffer(1)]]) {
            uint index = skinIndex(in.skin, model.skin, texels);
            if (index == 255) discard_fragment();
            return { index, model.identity.x };
        }

        struct PointVarying {
            float4 position [[position]];
            float size [[point_size]];
            uint color [[flat]];
            uint object [[flat]];
        };

        // Particles arrive placed on screen already; only the view rectangle maps them to clip space.
        vertex PointVarying particleVertex(uint id [[vertex_id]], device const ScreenPoint *points [[buffer(0)]],
                                           constant SceneUniforms &scene [[buffer(1)]]) {
            ScreenPoint point = points[id];
            float2 local = (point.placement.xy - scene.viewRect.xy) / scene.viewRect.zw;
            float4 position = float4(local.x * 2 - 1, 1 - local.y * 2, point.placement.z, 1);
            return { position, point.placement.w, point.color.x, point.color.y };
        }

        fragment IndexOutput particleFragment(PointVarying in [[stage_in]]) {
            return { in.color, in.object };
        }
        """

    static let calibrationShaders = """
        struct CalibrationVarying {
            float4 position [[position]];
            uint index [[flat]];
            uint object [[flat]];
        };

        vertex CalibrationVarying calibrationVertex(uint id [[vertex_id]],
                                                    device const CalibrationVertex *vertices [[buffer(0)]],
                                                    constant SceneUniforms &scene [[buffer(1)]]) {
            CalibrationVertex v = vertices[id];
            return { scene.worldToClip * v.position, v.identity.x, v.identity.y };
        }

        fragment IndexOutput calibrationFragment(CalibrationVarying in [[stage_in]]) {
            return { in.index, in.object };
        }
        """
}
