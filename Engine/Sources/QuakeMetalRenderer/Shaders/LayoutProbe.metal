// SPDX-License-Identifier: GPL-2.0-or-later
// Reports how the shader compiler lays out every record in ShaderTypes.h, so a test can prove that Swift lays
// each one out the same way. Records and fields are listed in the order of ShaderLayout.records
// (ShaderLayout.swift): a record or a field added there is added here, in the same place.
#include "ShaderTypes.h"

// One number of the report: counted always, written only while there is room for it.
#define REPORT(value) do { count += 1; if (count <= capacity) values[count] = (value); } while (0)
#define RECORD(type) REPORT(sizeof(type)); REPORT(alignof(type))
#define FIELD(type, field) REPORT(__builtin_offsetof(type, field))

// On entry values[0] is how many numbers fit after it; on return it is how many the probe has to report.
// Each record reports its size, its alignment, then one offset per field.
kernel void layoutProbe(device uint *values [[buffer(0)]]) {
    uint capacity = values[0];
    uint count = 0;

    RECORD(WorldVertex);
    FIELD(WorldVertex, position);
    FIELD(WorldVertex, texel);
    FIELD(WorldVertex, face);
    FIELD(WorldVertex, padding);

    RECORD(FaceRecord);
    FIELD(FaceRecord, plane);
    FIELD(FaceRecord, sAxis);
    FIELD(FaceRecord, tAxis);
    FIELD(FaceRecord, lightGrid);
    FIELD(FaceRecord, lighting);
    FIELD(FaceRecord, styles);

    RECORD(FaceFrame);
    FIELD(FaceFrame, texture);
    FIELD(FaceFrame, mipLevel);
    FIELD(FaceFrame, lightBits);
    FIELD(FaceFrame, highLightBits);

    RECORD(TextureRecord);
    FIELD(TextureRecord, mipOffsets);
    FIELD(TextureRecord, size);
    FIELD(TextureRecord, padding);

    RECORD(LightRecord);
    FIELD(LightRecord, originRadius);
    FIELD(LightRecord, minimumLight);

    RECORD(SceneUniforms);
    FIELD(SceneUniforms, worldToClip);
    FIELD(SceneUniforms, eye);
    FIELD(SceneUniforms, forward);
    FIELD(SceneUniforms, right);
    FIELD(SceneUniforms, up);
    FIELD(SceneUniforms, sky);
    FIELD(SceneUniforms, viewRect);
    FIELD(SceneUniforms, settings);

    RECORD(DrawUniforms);
    FIELD(DrawUniforms, modelToClip);
    FIELD(DrawUniforms, identity);

    RECORD(ModelVertex);
    FIELD(ModelVertex, position);
    FIELD(ModelVertex, skin);
    FIELD(ModelVertex, light);
    FIELD(ModelVertex, padding);

    RECORD(ModelUniforms);
    FIELD(ModelUniforms, modelToClip);
    FIELD(ModelUniforms, skin);
    FIELD(ModelUniforms, identity);

    RECORD(ScreenPoint);
    FIELD(ScreenPoint, placement);
    FIELD(ScreenPoint, color);

    RECORD(ScreenUniforms);
    FIELD(ScreenUniforms, viewRect);
    FIELD(ScreenUniforms, renderSize);
    FIELD(ScreenUniforms, warp);

    RECORD(CalibrationVertex);
    FIELD(CalibrationVertex, position);
    FIELD(CalibrationVertex, identity);

    values[0] = count;
}
