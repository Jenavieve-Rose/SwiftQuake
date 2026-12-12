// SPDX-License-Identifier: GPL-2.0-or-later
// The screen passes follow id Software's WinQuake d_scan.c (D_WarpScreen), screen.c (SCR_UpdateScreen: the
// 2D layer over the view) and vid_win.c (VID_SetPalette).

extension ShaderSource {
    static let screenShaders = """
        struct ScreenVarying {
            float4 position [[position]];
        };

        // One triangle that covers the viewport.
        vertex ScreenVarying screenVertex(uint id [[vertex_id]]) {
            float2 corner = float2((id << 1) & 2, id & 2);
            return { float4(corner * float2(2, -2) + float2(-1, 1), 0, 1) };
        }

        struct ScreenIndex {
            uint index [[color(0)]];
            uint veil [[color(1)]];
        };

        // D_WarpScreen in screen pixels: rows and columns pushed along by the sine of each other, scaled
        // into the view's render pixels so a sharper render keeps its detail inside each screen pixel.
        static int2 warpedPixel(float2 position, constant ScreenUniforms &screen, device const int *ripple) {
            float2 scale = float2(screen.renderSize.xy) / float2(screen.renderSize.zw);
            float2 local = position - float2(screen.viewRect.xy);
            int2 cell = int2(floor(local / scale));
            float2 within = local - float2(cell) * scale;
            int width = screen.warp.z;
            int height = screen.warp.w;
            int phase = screen.warp.y;
            int column = int(float(ripple[phase + cell.y] + cell.x) * float(width) / float(width + 6));
            int row = int(float(cell.y + ripple[phase + cell.x]) * float(height) / float(height + 6));
            float2 source = float2(screen.viewRect.xy) + float2(column, row) * scale + within;
            return int2(floor(source));
        }

        // The finished screen in palette indices: the 2D layer where it drew, else the (warped) view. A
        // see-through 2D pixel (512 and up) leaves the view in the index and goes to the veil instead.
        static ScreenIndex composed(float2 position, texture2d<uint> scene, device const ushort *overlay,
                                    device const int *ripple, constant ScreenUniforms &screen) {
            float2 layerScale = float2(screen.renderSize.zw) / float2(screen.renderSize.xy);
            int2 layer = min(int2(floor(position * layerScale)), screen.renderSize.zw - 1);
            uint drawn = overlay[layer.y * screen.renderSize.z + layer.x];
            if (drawn < 256) return { drawn, 0 };
            int2 pixel = int2(position);
            int4 view = screen.viewRect;
            bool inView = pixel.x >= view.x && pixel.y >= view.y && pixel.x < view.x + view.z && pixel.y < view.y + view.w;
            if (screen.warp.x != 0 && inView) {
                pixel = clamp(warpedPixel(position, screen, ripple), view.xy, view.xy + view.zw - 1);
            }
            uint veil = drawn >= 512 ? drawn - 511 : 0;
            return { scene.read(uint2(pixel)).r, veil };
        }

        fragment ScreenIndex composeFragment(ScreenVarying in [[stage_in]], texture2d<uint> scene [[texture(0)]],
                                             device const ushort *overlay [[buffer(0)]],
                                             device const int *ripple [[buffer(1)]],
                                             constant ScreenUniforms &screen [[buffer(2)]]) {
            return composed(in.position.xy, scene, overlay, ripple, screen);
        }

        // An index in its palette colour, with any see-through 2D pixel blended over it.
        static float4 shown(uint index, uint over, constant uchar *palette, float veilAlpha) {
            index *= 3;
            float3 color = float3(palette[index], palette[index + 1], palette[index + 2]);
            if (over != 0) {
                uint top = (over - 1) * 3;
                color = mix(color, float3(palette[top], palette[top + 1], palette[top + 2]), veilAlpha);
            }
            return float4(color, 255) / 255.0f;
        }

        // composeFragment and presentFragment in one pass: the screen pixel under this one, composed and shown.
        fragment float4 composePresentFragment(ScreenVarying in [[stage_in]], texture2d<uint> scene [[texture(0)]],
                                               constant uchar *palette [[buffer(0)]],
                                               constant float4 &imageRect [[buffer(1)]],
                                               constant float &veilAlpha [[buffer(2)]],
                                               device const ushort *overlay [[buffer(3)]],
                                               device const int *ripple [[buffer(4)]],
                                               constant ScreenUniforms &screen [[buffer(5)]]) {
            float2 size = float2(scene.get_width(), scene.get_height());
            float2 local = (in.position.xy - imageRect.xy) / imageRect.zw;
            float2 pixel = clamp(floor(local * size), float2(0), size - 1);
            ScreenIndex result = composed(pixel + 0.5f, scene, overlay, ripple, screen);
            return shown(result.index, result.veil, palette, veilAlpha);
        }

        // VID_SetPalette: each index shown in its palette colour, scaled into the image rectangle, with any
        // see-through 2D pixel blended over it.
        fragment float4 presentFragment(ScreenVarying in [[stage_in]], texture2d<uint> screen [[texture(0)]],
                                        texture2d<uint> veil [[texture(1)]],
                                        constant uchar *palette [[buffer(0)]],
                                        constant float4 &imageRect [[buffer(1)]],
                                        constant float &veilAlpha [[buffer(2)]]) {
            float2 size = float2(screen.get_width(), screen.get_height());
            float2 local = (in.position.xy - imageRect.xy) / imageRect.zw;
            uint2 pixel = uint2(clamp(floor(local * size), float2(0), size - 1));
            return shown(screen.read(pixel).r, veil.read(pixel).r, palette, veilAlpha);
        }
        """
}
