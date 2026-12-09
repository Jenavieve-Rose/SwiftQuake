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

        // R_BuildLightMap and R_AddDynamicLights for one lightmap sample: 8.8 shade, bright is low.
        static uint lightSample(FaceRecord face, int2 cell, int columns, int rows, uint lightBits,
                                device const uchar *lighting, constant int *styles,
                                constant LightRecord *lights, constant SceneUniforms &scene) {
            if (scene.settings.w == 0) return 0;
            uint block = uint(scene.settings.z) << 8;
            if (face.lighting.x >= 0) {
                int sample = face.lighting.x + cell.y * columns + cell.x;
                for (int slot = 0; slot < face.lighting.y; ++slot) {
                    uint style = face.styles[slot];
                    uint scale = style < 64 ? uint(styles[style]) : 0;
                    block += uint(lighting[sample + slot * columns * rows]) * scale;
                }
            }
            for (uint number = 0; number < uint(scene.settings.x); ++number) {
                if ((lightBits & (1u << number)) == 0) continue;
                LightRecord light = lights[number];
                float distance = dot(light.originRadius.xyz, face.plane.xyz) - face.plane.w;
                float radius = light.originRadius.w - fabs(distance);
                if (radius < light.minimumLight.x) continue;
                float reach = radius - light.minimumLight.x;
                float3 impact = light.originRadius.xyz - face.plane.xyz * distance;
                float localS = dot(impact, face.sAxis.xyz) + face.sAxis.w - float(face.lightGrid.x);
                float localT = dot(impact, face.tAxis.xyz) + face.tAxis.w - float(face.lightGrid.y);
                int t = abs(int(localT - float(cell.y * 16)));
                int s = abs(int(localS - float(cell.x * 16)));
                float falloff = float(s > t ? s + (t >> 1) : t + (s >> 1));
                if (falloff < reach) {
                    float brighter = float(block) + (radius - falloff) * 256.0f;
                    block = brighter >= 4294967040.0f ? 0xFFFFFFFFu : uint(max(brighter, 0.0f));
                }
            }
            int shade = (255 * 256 - as_type<int>(block)) >> 2;
            return uint(max(shade, 64));
        }

        // R_DrawSurfaceBlock8: corners stepped down both sides of the block, then right to left across it.
        static uint blockLight(FaceRecord face, int2 cache, uint mip, uint lightBits, device const uchar *lighting,
                               constant int *styles, constant LightRecord *lights, constant SceneUniforms &scene) {
            int shift = 4 - int(mip);
            int size = 1 << shift;
            int columns = (face.lightGrid.z >> 4) + 1;
            int rows = (face.lightGrid.w >> 4) + 1;
            int2 cell = cache >> shift;
            int2 within = cache & (size - 1);
            uint topLeft = lightSample(face, cell, columns, rows, lightBits, lighting, styles, lights, scene);
            uint topRight = lightSample(face, cell + int2(1, 0), columns, rows, lightBits, lighting, styles, lights, scene);
            uint bottomLeft = lightSample(face, cell + int2(0, 1), columns, rows, lightBits, lighting, styles, lights, scene);
            uint bottomRight = lightSample(face, cell + int2(1, 1), columns, rows, lightBits, lighting, styles, lights, scene);
            uint leftStep = (bottomLeft - topLeft) >> uint(shift);
            uint rightStep = (bottomRight - topRight) >> uint(shift);
            uint left = topLeft + uint(within.y) * leftStep;
            uint right = topRight + uint(within.y) * rightStep;
            uint step = as_type<uint>(as_type<int>(left - right) >> shift);
            return right + uint(size - 1 - within.x) * step;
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
        static uint turbulentIndex(float2 texel, FaceRecord face, TextureRecord texture, device const uchar *texels,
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
            FaceRecord face = faces[in.face];
            FaceFrame state = frames[in.face - draw.identity.y];
            IndexOutput out;
            out.object = draw.identity.x | in.face;
            if (face.lighting.z == 1) {
                out.index = skyIndex(in.position.xy, scene, skyTile);
                return out;
            }
            TextureRecord texture = textures[state.texture];
            if (face.lighting.z == 2) {
                out.index = turbulentIndex(in.texel, face, texture, texels, ripple, scene.settings.y);
                return out;
            }
            uint mip = state.mipLevel;
            int2 minimum = face.lightGrid.xy >> mip;
            int2 size = max(face.lightGrid.zw >> mip, int2(1));
            int2 cache = clamp(int2(floor(in.texel / float(1u << mip))) - minimum, int2(0), size - 1);
            int2 textureSize = max(int2(texture.size >> mip), int2(1));
            int2 wrapped = ((minimum + cache) % textureSize + textureSize) % textureSize;
            uint color = texels[texture.mipOffsets[mip] + uint(wrapped.y * textureSize.x + wrapped.x)];
            uint light = blockLight(face, cache, mip, state.lightBits, lighting, styles, lights, scene);
            out.index = colormap[(light & 0xFF00u) + color];
            return out;
        }
        """
}
