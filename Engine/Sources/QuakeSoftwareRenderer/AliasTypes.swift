// SPDX-License-Identifier: GPL-2.0-or-later
// Vertex records and clip flags follow id Software's WinQuake r_shared.h (finalvert_t, auxvert_t, ALIAS_*_CLIP)
// and r_alias.c (aliastransform, the per-model lighting globals).
import QuakeAssets
import QuakeFoundation

/// Which sides of the view a projected alias vertex lies beyond, plus the skin-seam marker (`ALIAS_*`).
struct AliasClipFlags: OptionSet, Sendable {
    let rawValue: UInt32
    static let left = AliasClipFlags(rawValue: 0x01)
    static let top = AliasClipFlags(rawValue: 0x02)
    static let right = AliasClipFlags(rawValue: 0x04)
    static let bottom = AliasClipFlags(rawValue: 0x08)
    /// Nearer than the near clip plane.
    static let near = AliasClipFlags(rawValue: 0x10)
    /// The vertex sits on the skin seam, so back-facing triangles shift its `s` by half the skin.
    static let onSeam = AliasClipFlags(rawValue: 0x20)
    static let screenSides: AliasClipFlags = [.left, .top, .right, .bottom]
    static let anySide: AliasClipFlags = [.left, .top, .right, .bottom, .near]
}

/// A projected alias vertex (`finalvert_t`): screen position, skin position in 16.16, light and inverse depth.
struct FinalVertex: Sendable {
    var x: Int32 = 0
    var y: Int32 = 0
    var s: Int32 = 0
    var t: Int32 = 0
    var light: Int32 = 0
    var depth: Int32 = 0
    var flags: AliasClipFlags = []
}

/// A 3 by 4 affine transform stored as rows (`float [3][4]`).
typealias AffineRows = [3 of SIMD4<Float>]

/// The lighting R_DrawEntitiesOnList passes to R_AliasDrawModel (`alight_t`).
package struct AliasLighting: Sendable, Equatable {
    package var ambient: Int32
    package var shade: Int32

    package init(ambient: Int32, shade: Int32) {
        self.ambient = ambient
        self.shade = shade
    }
}

/// Everything one alias model draw shares between setup, clipping and rasterizing.
struct AliasDrawSetup: Sendable {
    var skin: [UInt8] = []
    var skinWidth: Int32 = 0
    /// Half the skin width in 16.16, added to seam vertices of back-facing triangles.
    var seamAdjust: Int32 = 0
    /// The 64 light levels of 256 entries the skin is shaded through: the colormap or a player's translation.
    var colormap: [UInt8] = []
    var ambient: Int32 = 0
    var shade: Float = 0
    /// The light direction in the model's own axes (`r_plightvec`).
    var lightVector = SIMD3<Float>.zero
    var inverseDepthScale: Float = 0
    /// Draw by recursive subdivision (`r_affinetridesc.drawtype`).
    var subdivides = false
    var transform: AffineRows = .init(repeating: .zero)
}

/// The working buffers of the alias path, allocated once (`finalverts`, `auxverts`, r_aclip.c's `fv` and `av`).
struct AliasDrawState {
    var setup = AliasDrawSetup()
    var finalVertices: [FinalVertex]
    var viewVertices: [SIMD3<Float>]
    /// The two ping-pong polygons of the triangle clipper and the view-space corners z-clipping reads.
    var clipPolygons: [2 of [8 of FinalVertex]] = .init(repeating: .init(repeating: FinalVertex()))
    var clipViewVertices: [8 of SIMD3<Float>] = .init(repeating: .zero)
    var rasterizer = AliasRasterizer()

    init() {
        finalVertices = Array(repeating: FinalVertex(), count: AliasModel.maximumVertexCount)
        viewVertices = Array(repeating: .zero, count: AliasModel.maximumVertexCount)
    }
}

extension AnimationSequence {
    /// R_AliasSetupSkin, R_AliasSetupFrame and R_GetSpriteframe: the item showing at the client time plus the
    /// entity's sync offset, computed in single precision. The last item covers any rounding past the end.
    package func element(clientTime: Double, syncBase: Float) -> Element {
        switch self {
        case .single(let element):
            return element
        case .sequence(let items):
            return items[elementIndex(clientTime: clientTime, syncBase: syncBase)].element
        }
    }

    /// Which item `element(clientTime:syncBase:)` picks: 0 for a single item.
    package func elementIndex(clientTime: Double, syncBase: Float) -> Int {
        guard case .sequence(let items) = self else { return 0 }
        let full = items[items.count - 1].endTime
        let time = Float(clientTime + Double(syncBase))
        let target = time - Float(Int32(saturating: time / full)) * full
        return items.dropLast().firstIndex(where: { $0.endTime > target }) ?? items.count - 1
    }
}
