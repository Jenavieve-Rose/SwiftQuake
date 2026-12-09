// SPDX-License-Identifier: GPL-2.0-or-later
// Face selection follows id Software's WinQuake r_main.c (R_MarkLeaves), r_bsp.c (R_RecursiveWorldNode:
// leaves in the PVS and the frustum, faces turned toward the eye with BACKFACE_EPSILON), r_light.c
// (R_MarkLights) and d_edge.c (D_MipLevelForScale on the face's nearest inverse depth).
import QuakeAssets
import QuakeClient
import QuakeSoftwareRenderer
import simd

/// The camera of one frame as the CPU side of the renderer uses it: WinQuake's axes and frustum, and how
/// render pixels relate to the 320 by 200 screen.
struct FrameView {
    let camera: Camera
    let orientation: ViewOrientation
    let projection: ViewProjection
    /// Render pixels per screen pixel, across and down.
    let renderScale: SIMD2<Float>

    /// `scale_for_mip` measured in render pixels, so a sharper render picks sharper mip levels.
    var mipScale: Float {
        max(projection.xScale * renderScale.x, projection.yScale * renderScale.y)
    }

    /// Whether a box lies at least partly inside the four frustum planes.
    func mayShow(_ bounds: BSPBounds) -> Bool {
        for index in 0..<4 {
            let plane = orientation.clipPlanes[index]
            let corner = SIMD3<Float>(
                plane.normal.x >= 0 ? bounds.maximum.x : bounds.minimum.x,
                plane.normal.y >= 0 ? bounds.maximum.y : bounds.minimum.y,
                plane.normal.z >= 0 ? bounds.maximum.z : bounds.minimum.z)
            if dot(corner, plane.normal) - plane.distance < 0 { return false }
        }
        return true
    }
}

/// Which faces a frame draws and how.
enum FaceVisibility {
    /// `BACKFACE_EPSILON`.
    static let backFaceEpsilon: Float = 0.01
    /// `NEAR_CLIP`: inverse depth is taken no nearer than this.
    static let nearClip: Float = 0.01

    /// The world faces in leaves the camera's PVS reaches and the frustum touches, turned toward the eye.
    static func worldFaces(of map: BSPMap, visible: PotentiallyVisibleSet, view: FrameView) -> [Int] {
        var seen = [Bool](repeating: false, count: map.faces.count)
        var faces: [Int] = []
        let worldFaces = map.world.faceRange
        for leaf in map.leaves.indices.dropFirst() where visible.contains(leaf: leaf) {
            guard view.mayShow(map.leaves[leaf].bounds) else { continue }
            for mark in map.leaves[leaf].markSurfaceRange {
                let face = map.markSurfaces[mark]
                guard worldFaces.contains(face), !seen[face] else { continue }
                seen[face] = true
                if isTurnedToward(face, in: map, eye: view.camera.origin) { faces.append(face) }
            }
        }
        return faces
    }

    /// The faces of a brush entity's model turned toward the eye, seen from `eye` in the model's own frame.
    static func entityFaces(_ range: Range<Int>, of map: BSPMap, eye: SIMD3<Float>) -> [Int] {
        range.filter { isTurnedToward($0, in: map, eye: eye) }
    }

    static func isTurnedToward(_ face: Int, in map: BSPMap, eye: SIMD3<Float>) -> Bool {
        let record = map.faces[face]
        let plane = map.planes[record.planeIndex]
        let distance = dot(eye, plane.normal) - plane.distance
        return record.isOnBackSide ? distance < -backFaceEpsilon : distance > backFaceEpsilon
    }

    /// D_MipLevelForScale for a face: its nearest visible corner's inverse depth, after the corners are
    /// clipped to the frustum, times the mip scale and the texture's density.
    static func mipLevel(
        of face: Int, in map: BSPMap, surfaces: BrushSurfaces, modelToWorld: simd_float4x4, view: FrameView
    ) -> Int {
        var corners = map.vertexIndices(ofFace: face).map { index -> SIMD3<Float> in
            let point = modelToWorld * SIMD4(map.vertices[index], 1)
            return SIMD3(point.x, point.y, point.z)
        }
        for index in 0..<4 {
            corners = clip(corners, to: view.orientation.clipPlanes[index])
            if corners.isEmpty { return 0 }
        }
        var nearest: Float = 0
        for corner in corners {
            let depth = max(dot(corner - view.camera.origin, view.orientation.forward), nearClip)
            nearest = max(nearest, 1 / depth)
        }
        let density = surfaces.mipAdjust[surfaces.surfaces[face].textureInfoIndex]
        return SoftwareRenderer.mipLevel(forScale: nearest * view.mipScale * density)
    }

    // One step of polygon clipping: the corners on the plane's front, plus each edge's crossing.
    private static func clip(_ corners: [SIMD3<Float>], to plane: ClipPlane) -> [SIMD3<Float>] {
        var kept: [SIMD3<Float>] = []
        for (index, corner) in corners.enumerated() {
            let next = corners[(index + 1) % corners.count]
            let here = dot(corner, plane.normal) - plane.distance
            let there = dot(next, plane.normal) - plane.distance
            if here >= 0 { kept.append(corner) }
            if (here >= 0) != (there >= 0) { kept.append(corner + (next - corner) * (here / (here - there))) }
        }
        return kept
    }
}

/// R_MarkLights: for each face of the world map, which of the frame's dynamic lights reach it, one bit per
/// light. Only the world map's faces take dynamic light, as WinQuake's surface cache allows.
struct DynamicLightMarks {
    /// `MAX_DLIGHTS`.
    static let capacity = 32

    private(set) var bits: [UInt32]

    init(faceCount: Int) {
        bits = [UInt32](repeating: 0, count: faceCount)
    }

    /// Marks faces under `root` for every light; a brush entity passes its own head node.
    mutating func mark(_ lights: [DynamicLight], from root: BSPChild, in map: BSPMap) {
        for (number, light) in lights.prefix(Self.capacity).enumerated() {
            mark(light, bit: 1 << UInt32(number), child: root, map: map)
        }
    }

    private mutating func mark(_ light: DynamicLight, bit: UInt32, child: BSPChild, map: BSPMap) {
        guard case .node(let index) = child else { return }
        let node = map.nodes[index]
        let plane = map.planes[node.planeIndex]
        let distance = dot(light.origin, plane.normal) - plane.distance
        if distance > light.radius { return mark(light, bit: bit, child: node.front, map: map) }
        if distance < -light.radius { return mark(light, bit: bit, child: node.back, map: map) }
        for face in node.faceRange where bits.indices.contains(face) { bits[face] |= bit }
        mark(light, bit: bit, child: node.front, map: map)
        mark(light, bit: bit, child: node.back, map: map)
    }
}
