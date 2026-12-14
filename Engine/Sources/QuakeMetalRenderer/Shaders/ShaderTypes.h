// SPDX-License-Identifier: GPL-2.0-or-later
// The records Swift hands the GPU, and the two values every scene pixel is drawn as. Each record mirrors a
// struct of the same name in ShaderTypes.swift; only 4-wide and 2-wide vectors, 32-bit scalars and float4x4
// are used, so Swift and the Metal Shading Language agree on size and alignment, and LayoutProbe.metal lets a
// test check every offset.
#pragma once

#include <metal_stdlib>
using namespace metal;

struct WorldVertex { float4 position; float2 texel; uint face; uint padding; };
struct FaceRecord { float4 plane; float4 sAxis; float4 tAxis; int4 lightGrid; int4 lighting; uint4 styles; };
struct FaceFrame { uint texture; uint mipLevel; uint lightBits; uint highLightBits; };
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
