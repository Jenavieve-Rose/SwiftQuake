// SPDX-License-Identifier: GPL-2.0-or-later
// The world shader follows id Software's WinQuake r_surf.c (R_BuildLightMap, R_AddDynamicLights,
// R_DrawSurfaceBlock8_mip0…3), d_sky.c (D_Sky_uv_To_st) and d_scan.c (Turbulent8). Integer steps keep C's
// 32-bit wrapping, because the light interpolation's high bits leak into the colormap row.

/// The Metal Shading Language source of every SwiftQuake GPU program, compiled once per device.
enum ShaderSource {
    static var library: String {
        [declarations, worldShaders, modelShaders, screenShaders, calibrationShaders, layoutProbe].joined(
            separator: "\n")
    }

    /// The records shared with Swift (`ShaderTypes.swift`).
    static let declarations = """
        #include <metal_stdlib>
        using namespace metal;

        struct WorldVertex { float4 position; float2 texel; uint face; uint padding; };
        struct FaceRecord { float4 plane; float4 sAxis; float4 tAxis; int4 lightGrid; int4 lighting; uint4 styles; };
        struct FaceFrame { uint texture; uint mipLevel; uint lightBits; uint padding; };
        struct TextureRecord { uint4 mipOffsets; uint2 size; uint2 padding; };
        struct LightRecord { float4 originRadius; float4 minimumLight; };
        struct SceneUniforms {
            float4x4 worldToClip; float4 eye; float4 forward; float4 right; float4 up;
            float4 sky; float4 viewRect; int4 settings;
        };
        struct DrawUniforms { float4x4 modelToClip; uint4 identity; };
        struct ModelVertex { float4 position; float2 skin; float light; float padding; };
        struct ModelUniforms { float4x4 modelToClip; uint4 skin; uint4 identity; };
        struct ScreenPoint { float4 placement; uint4 color; };
        struct ScreenUniforms { int4 viewRect; int4 renderSize; int4 warp; };
        struct CalibrationVertex { float4 position; uint4 identity; };

        struct IndexOutput {
            uint index [[color(0)]];
            uint object [[color(1)]];
        };
        """

    static let worldShaders = """
        struct WorldVarying {
            float4 position [[position]];
            float2 texel;
            uint face [[flat]];
        };

        vertex WorldVarying worldVertex(uint id [[vertex_id]], device const WorldVertex *vertices [[buffer(0)]],
                                        constant DrawUniforms &draw [[buffer(1)]]) {
            WorldVertex v = vertices[id];
            return { draw.modelToClip * v.position, v.texel, v.face };
        }

        // R_AddDynamicLights for the four lightmap samples around a pixel.
        static uint4 addDynamicLights(uint4 blocks, device const FaceRecord &face, int2 cell, uint lightBits,
                                      constant LightRecord *lights) {
            while (lightBits != 0) {
                uint number = ctz(lightBits);
                lightBits &= lightBits - 1;
                LightRecord light = lights[number];
                float distance = dot(light.originRadius.xyz, face.plane.xyz) - face.plane.w;
                float radius = light.originRadius.w - fabs(distance);
                if (radius < light.minimumLight.x) continue;
                float reach = radius - light.minimumLight.x;
                float3 impact = light.originRadius.xyz - face.plane.xyz * distance;
                float localS = dot(impact, face.sAxis.xyz) + face.sAxis.w - float(face.lightGrid.x);
                float localT = dot(impact, face.tAxis.xyz) + face.tAxis.w - float(face.lightGrid.y);
                for (uint corner = 0; corner < 4; ++corner) {
                    int2 at = cell + int2(corner & 1, corner >> 1);
                    int t = abs(int(localT - float(at.y * 16)));
                    int s = abs(int(localS - float(at.x * 16)));
                    float falloff = float(s > t ? s + (t >> 1) : t + (s >> 1));
                    if (falloff < reach) {
                        float brighter = float(blocks[corner]) + (radius - falloff) * 256.0f;
                        blocks[corner] = brighter >= 4294967040.0f ? 0xFFFFFFFFu : uint(max(brighter, 0.0f));
                    }
                }
            }
            return blocks;
        }

        // R_BuildLightMap for the four lightmap samples around a pixel (top left, top right, bottom left,
        // bottom right): 8.8 shades, bright is low.
        static uint4 lightSamples(device const FaceRecord &face, int2 cell, uint lightBits,
                                  device const uchar *lighting, constant int *styles,
                                  constant LightRecord *lights, constant SceneUniforms &scene) {
            if (scene.settings.w == 0) return uint4(0);
            uint4 blocks = uint4(uint(scene.settings.z) << 8);
            int2 grid = (face.lightGrid.zw >> 4) + 1;
            int4 source = face.lighting;
            if (source.x >= 0) {
                device const uchar *sample = lighting + source.x + cell.y * grid.x + cell.x;
                uint4 faceStyles = face.styles;
                for (int slot = 0; slot < source.y; ++slot) {
                    uint style = faceStyles[slot];
                    if (style < 64) {
                        uint4 corners = uint4(sample[0], sample[1], sample[grid.x], sample[grid.x + 1]);
                        blocks += corners * uint(styles[style]);
                    }
                    sample += grid.x * grid.y;
                }
            }
            if (lightBits != 0) blocks = addDynamicLights(blocks, face, cell, lightBits, lights);
            return uint4(max((255 * 256 - as_type<int4>(blocks)) >> 2, int4(64)));
        }

        // R_DrawSurfaceBlock8: corners stepped down both sides of the block, then right to left across it.
        static uint blockLight(device const FaceRecord &face, int2 cache, uint mip, uint lightBits,
                               device const uchar *lighting, constant int *styles, constant LightRecord *lights,
                               constant SceneUniforms &scene) {
            int shift = 4 - int(mip);
            int size = 1 << shift;
            int2 within = cache & (size - 1);
            uint4 corners = lightSamples(face, cache >> shift, lightBits, lighting, styles, lights, scene);
            uint2 sides = corners.xy + uint(within.y) * ((corners.zw - corners.xy) >> uint(shift));
            uint step = as_type<uint>(as_type<int>(sides.x - sides.y) >> shift);
            return sides.y + uint(size - 1 - within.x) * step;
        }

        // D_Sky_uv_To_st at this pixel's place on the 320 by 200 screen, then the 128 by 128 tile.
        static uint skyIndex(float2 pixel, constant SceneUniforms &scene, device const uchar *tile) {
            float u = pixel.x * scene.sky.z - 0.5f;
            float v = pixel.y * scene.sky.w - 0.5f;
            float wu = 8192.0f * (u - 160.0f) / scene.sky.y;
            float wv = 8192.0f * (100.0f - v) / scene.sky.y;
            float3 end = 4096.0f * scene.forward.xyz + wu * scene.right.xyz + wv * scene.up.xyz;
            end.z *= 3;
            end = normalize(end);
            int s = int((scene.sky.x + 378.0f * end.x) * 65536.0f);
            int t = int((scene.sky.x + 378.0f * end.y) * 65536.0f);
            return tile[((t >> 16) & 127) * 128 + ((s >> 16) & 127)];
        }

        // Turbulent8: each coordinate pushed along by the sine of the other, in a 64 by 64 texture.
        static uint turbulentIndex(float2 texel, device const FaceRecord &face,
                                   device const TextureRecord &texture, device const uchar *texels,
                                   device const int *ripple, int phase) {
            int mask = (128 << 16) - 1;
            int s = int((texel.x - float(face.lightGrid.x)) * 65536.0f) & mask;
            int t = int((texel.y - float(face.lightGrid.y)) * 65536.0f) & mask;
            int column = ((s + ripple[phase + ((t >> 16) & 127)]) >> 16) & 63;
            int row = ((t + ripple[phase + ((s >> 16) & 127)]) >> 16) & 63;
            uint offset = uint(row * 64 + column);
            return offset < texture.size.x * texture.size.y ? texels[texture.mipOffsets.x + offset] : 0;
        }

        fragment IndexOutput worldFragment(WorldVarying in [[stage_in]],
                                           device const FaceRecord *faces [[buffer(0)]],
                                           device const FaceFrame *frames [[buffer(1)]],
                                           device const TextureRecord *textures [[buffer(2)]],
                                           device const uchar *texels [[buffer(3)]],
                                           device const uchar *lighting [[buffer(4)]],
                                           constant int *styles [[buffer(5)]],
                                           device const uchar *colormap [[buffer(6)]],
                                           constant LightRecord *lights [[buffer(7)]],
                                           constant SceneUniforms &scene [[buffer(8)]],
                                           device const uchar *skyTile [[buffer(9)]],
                                           device const int *ripple [[buffer(10)]],
                                           constant DrawUniforms &draw [[buffer(11)]]) {
            device const FaceRecord &face = faces[in.face];
            FaceFrame state = frames[in.face - draw.identity.y];
            int kind = face.lighting.z;
            IndexOutput out;
            out.object = draw.identity.x | in.face;
            if (kind == 1) {
                out.index = skyIndex(in.position.xy, scene, skyTile);
                return out;
            }
            device const TextureRecord &texture = textures[state.texture];
            if (kind == 2) {
                out.index = turbulentIndex(in.texel, face, texture, texels, ripple, scene.settings.y);
                return out;
            }
            uint mip = state.mipLevel;
            int4 grid = face.lightGrid;
            int2 minimum = grid.xy >> mip;
            int2 size = max(grid.zw >> mip, int2(1));
            int2 cache = clamp(int2(floor(in.texel / float(1u << mip))) - minimum, int2(0), size - 1);
            int2 textureSize = max(int2(texture.size >> mip), int2(1));
            int2 wrapped = minimum + cache;
            if (all((textureSize & (textureSize - 1)) == 0)) {
                wrapped &= textureSize - 1;
            } else {
                wrapped %= textureSize;
                wrapped += select(int2(0), textureSize, wrapped < 0);
            }
            uint color = texels[texture.mipOffsets[mip] + uint(wrapped.y * textureSize.x + wrapped.x)];
            uint light = blockLight(face, cache, mip, state.lightBits, lighting, styles, lights, scene);
            out.index = colormap[(light & 0xFF00u) + color];
            return out;
        }
        """
}
