// SPDX-License-Identifier: GPL-2.0-or-later
// Presentation replaces WinQuake's VID_Update (vid_win.c): the software renderer's screen, already expanded
// through the palette into a texture, is drawn into the window with nearest sampling so every screen pixel
// stays a sharp block.
#include <metal_stdlib>
using namespace metal;

// One triangle that covers the viewport; texture coordinates run 0 to 1 across it.
struct Corner {
    float4 position [[position]];
    float2 coordinate;
};

vertex Corner presentVertex(uint vertexID [[vertex_id]]) {
    float2 coordinate = float2((vertexID << 1) & 2, vertexID & 2);
    Corner corner;
    corner.position = float4(coordinate * float2(2, -2) + float2(-1, 1), 0, 1);
    corner.coordinate = coordinate;
    return corner;
}

fragment float4 presentFragment(Corner corner [[stage_in]], texture2d<float> screen [[texture(0)]]) {
    constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
    return screen.sample(nearest, corner.coordinate);
}
