// SPDX-License-Identifier: GPL-2.0-or-later
// Calibration panels: flat quads that write a chosen palette index and object ID, so tests can check what
// the scene's targets hold and how the presentation passes show it.
#include "ShaderTypes.h"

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
