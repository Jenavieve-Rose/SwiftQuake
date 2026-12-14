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
///
/// `MetalRenderer` makes one value at the start of each frame and passes it to
/// ``FramePlan/build(_:view:level:renderer:arena:)``, which hands it on to ``FaceVisibility`` and the rest
/// of the frame builder. The members are the same values the software renderer works from, so the Metal
/// renderer culls and picks mip levels as WinQuake does.
///
/// ```swift
/// let view = FrameView(camera: camera, orientation: orientation, projection: projection, renderScale: scale)
/// let faces = FaceVisibility.worldFaces(of: map, visible: visible, view: view)
/// ```
struct FrameView {
    /// The camera's position, angles and field of view for the frame.
    let camera: Camera

    /// The camera's forward, right and up axes, its origin and its four frustum side planes.
    let orientation: ViewOrientation

    /// The projection's scales, centre, view rectangle and particle limits, in screen pixels.
    let projection: ViewProjection

    /// Render pixels per screen pixel, across and down.
    let renderScale: SIMD2<Float>

    /// `scale_for_mip` measured in render pixels, so a sharper render picks sharper mip levels.
    var mipScale: Float {
        max(projection.xScale * renderScale.x, projection.yScale * renderScale.y)
    }

    /// Returns `true` if a box lies at least partly inside the four frustum planes; otherwise, `false`.
    ///
    /// For each of the four side planes, the test takes the box's corner furthest along the plane's
    /// normal and rejects the box when even that corner is behind the plane. A box can pass without being
    /// visible, because the test doesn't look at the near plane.
    ///
    /// ```swift
    /// guard view.mayShow(map.leaves[leaf].bounds) else { continue }
    /// ```
    ///
    /// - Parameter bounds: The box to test, in world units.
    /// - Returns: `false` when the box is wholly outside one of the planes.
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

/// The CPU-side choices of which brush faces a frame draws and at which mip level.
///
/// The Metal renderer draws a face only if WinQuake's software renderer would have considered it: the
/// face is in a leaf the player's potentially visible set reaches, the leaf touches the frustum, and the
/// face points toward the eye. This enum holds those tests as static functions. It has no state; the
/// results go into ``FramePlan`` through ``FrameBuilder/addBrushes()``.
///
/// ```swift
/// let faces = FaceVisibility.worldFaces(of: worldMap, visible: frame.potentiallyVisibleSet, view: view)
/// let mip = FaceVisibility.mipLevel(of: faces[0], in: geometry, modelToWorld: nil, view: view)
/// ```
enum FaceVisibility {
    /// How far the eye must be from a face's plane for the face to count as turned toward it.
    ///
    /// This is WinQuake's `BACKFACE_EPSILON`.
    static let backFaceEpsilon: Float = 0.01

    /// The smallest depth ``mipLevel(of:in:modelToWorld:view:)`` uses, so that inverse depth stays finite.
    ///
    /// This is WinQuake's `NEAR_CLIP`.
    static let nearClip: Float = 0.01

    /// Returns the world faces in leaves the camera's PVS reaches and the frustum touches, turned toward the eye.
    ///
    /// The walk skips leaf 0, the solid leaf outside the map. Each face appears once, even when several
    /// leaves list it. Only faces of the world model (`map.world`) count; faces of brush entities that
    /// are part of the same map are chosen by ``entityFaces(_:of:eye:)`` instead.
    ///
    /// ```swift
    /// let faces = FaceVisibility.worldFaces(of: worldMap, visible: frame.potentiallyVisibleSet, view: view)
    /// ```
    ///
    /// - Parameters:
    ///   - map: The level's map.
    ///   - visible: The leaves visible from the camera's leaf.
    ///   - view: The frame's camera, whose frustum and origin the faces are tested against.
    /// - Returns: The indices into `map.faces` of the faces to draw, in the order the leaves list them.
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

    /// Returns the faces of a brush entity's model turned toward the eye, seen from `eye` in the model's own frame.
    ///
    /// ```swift
    /// let eye = ClipSpace.modelPoint(ofWorld: frame.camera.origin, modelToWorld: entity.modelToWorld)
    /// let faces = FaceVisibility.entityFaces(entity.faces, of: entity.brush.map, eye: eye)
    /// ```
    ///
    /// - Parameters:
    ///   - range: The indices of the model's faces in `map.faces`.
    ///   - map: The map that holds the model.
    ///   - eye: The camera's position in the model's own space, so that the model's rotation is undone.
    /// - Returns: The faces of `range` that face `eye`, in order.
    static func entityFaces(_ range: Range<Int>, of map: BSPMap, eye: SIMD3<Float>) -> [Int] {
        range.filter { isTurnedToward($0, in: map, eye: eye) }
    }

    /// Returns `true` if a face looks toward `eye`; otherwise, `false`.
    ///
    /// The eye must be more than ``backFaceEpsilon`` in front of the face's plane, allowing for a face on
    /// the plane's back side, which looks the other way. An eye within that distance of the plane counts
    /// as turned away.
    ///
    /// - Parameters:
    ///   - face: The index of the face in `map.faces`.
    ///   - map: The map that holds the face and its plane.
    ///   - eye: The viewpoint, in the same space as the map's planes.
    /// - Returns: Whether the face is turned toward `eye`.
    static func isTurnedToward(_ face: Int, in map: BSPMap, eye: SIMD3<Float>) -> Bool {
        let record = map.faces[face]
        let plane = map.planes[record.planeIndex]
        let distance = dot(eye, plane.normal) - plane.distance
        return record.isOnBackSide ? distance < -backFaceEpsilon : distance > backFaceEpsilon
    }

    /// Returns the mip level a face is drawn at, following WinQuake's `D_MipLevelForScale` (`d_edge.c`).
    ///
    /// The scale is the inverse depth of the face's nearest corner, after the corners are clipped to the
    /// four frustum side planes, times ``FrameView/mipScale`` and the texture's density. The renderer
    /// picks one level for the whole face, as the software renderer's surface cache does. A face with no
    /// corners, or one that the frustum clips away completely, gets level 0.
    ///
    /// ```swift
    /// let mip = FaceVisibility.mipLevel(of: face, in: geometry, modelToWorld: nil, view: view)
    /// ```
    ///
    /// - Parameters:
    ///   - face: The index of the face in the model's faces.
    ///   - geometry: The vertices, indices and surface data of the brush model.
    ///   - modelToWorld: The transform that places the model's corners in the world, or `nil` for the
    ///     world model, whose corners are already placed.
    ///   - view: The frame's camera, for its frustum, origin and forward axis.
    /// - Returns: A mip level, with 0 the largest.
    static func mipLevel(of face: Int, in geometry: BrushGeometry, modelToWorld: simd_float4x4?, view: FrameView) -> Int
    {
        let range = geometry.faceVertexRanges[face]
        guard !range.isEmpty else { return 0 }
        // One polygon is clipped back and forth between the two halves. A clip at most doubles the corners, and
        // adds only one to a convex face, so a face that outgrows its half is not a polygon Quake could load.
        let capacity = range.count * 2 + 8
        return withUnsafeTemporaryAllocation(of: SIMD3<Float>.self, capacity: capacity * 2) { storage in
            guard let base = storage.baseAddress else { return 0 }
            var corners = base
            var spare = base + capacity
            var count = 0
            for index in range {
                let vertex = geometry.vertices[index].position
                let point = modelToWorld.map { $0 * vertex } ?? vertex
                (corners + count).initialize(to: SIMD3(point.x, point.y, point.z))
                count += 1
            }
            for index in 0..<4 {
                let plane = view.orientation.clipPlanes[index]
                guard let kept = clip(corners, count: count, to: plane, into: spare, capacity: capacity) else {
                    continue
                }
                if kept == 0 { return 0 }
                swap(&corners, &spare)
                count = kept
            }
            var nearest: Float = 0
            for index in 0..<count {
                let depth = max(dot(corners[index] - view.camera.origin, view.orientation.forward), nearClip)
                nearest = max(nearest, 1 / depth)
            }
            let surface = geometry.surfaces.surfaces[face].textureInfoIndex
            return SoftwareRenderer.mipLevel(
                forScale: nearest * view.mipScale * geometry.surfaces.mipAdjust[surface])
        }
    }

    /// Clips a polygon against one plane, keeping the part in front of it.
    ///
    /// The result is the corners on the plane's front side, plus the point where each edge crosses the
    /// plane. The polygon must be convex.
    ///
    /// - Parameters:
    ///   - corners: The polygon's corners, in order.
    ///   - count: How many corners `corners` holds.
    ///   - plane: The plane to clip against; a point is in front when its distance from the plane isn't
    ///     negative.
    ///   - kept: Space for the clipped polygon's corners, apart from `corners`.
    ///   - capacity: How many corners `kept` has room for. A face that needs more stops the program.
    /// - Returns: How many corners `kept` holds, or `nil` when the plane cuts nothing and the polygon
    ///   stands as it is.
    private static func clip(
        _ corners: UnsafeMutablePointer<SIMD3<Float>>, count: Int, to plane: ClipPlane,
        into kept: UnsafeMutablePointer<SIMD3<Float>>, capacity: Int
    ) -> Int? {
        var isCut = false
        for index in 0..<count where !(dot(corners[index], plane.normal) - plane.distance >= 0) { isCut = true }
        guard isCut else { return nil }
        var keptCount = 0
        func keep(_ corner: SIMD3<Float>) {
            precondition(keptCount < capacity, "a face with too many corners")
            (kept + keptCount).initialize(to: corner)
            keptCount += 1
        }
        for index in 0..<count {
            let corner = corners[index]
            let next = corners[index + 1 == count ? 0 : index + 1]
            let here = dot(corner, plane.normal) - plane.distance
            let there = dot(next, plane.normal) - plane.distance
            if here >= 0 { keep(corner) }
            if (here >= 0) != (there >= 0) { keep(corner + (next - corner) * (here / (here - there))) }
        }
        return keptCount
    }
}

/// For each face of the world map, which of the frame's dynamic lights reach it, one bit per light.
///
/// This follows WinQuake's `R_MarkLights` (`r_light.c`). Only the world map's faces take dynamic light,
/// as WinQuake's surface cache allows. ``FrameBuilder/addBrushes()`` makes one value for each frame, marks
/// the lights on it, and copies each face's bits into that face's ``FaceFrame/lightBits`` and
/// ``FaceFrame/highLightBits``.
///
/// ```swift
/// var marks = DynamicLightMarks(faceCount: worldMap.faces.count)
/// marks.mark(Array(frame.lights), from: .node(0), in: worldMap)
/// let lightBits = marks.bits[face]
/// ```
struct DynamicLightMarks {
    /// The most lights that can be marked, because each takes one bit of a face's 64-bit word.
    ///
    /// This is vkQuake's `MAX_DLIGHTS`. The classic profile never has more than WinQuake's 32.
    static let capacity = 64

    /// One word for each face of the map: bit `n` is set when the frame's light `n` reaches the face.
    private(set) var bits: [UInt64]

    /// Creates marks for a map, with no light reaching any face.
    ///
    /// - Parameter faceCount: The number of faces in the map.
    init(faceCount: Int) {
        bits = [UInt64](repeating: 0, count: faceCount)
    }

    /// Marks the faces under `root` that each light reaches.
    ///
    /// A light reaches a face when the face's node plane is within the light's radius of its origin. Only
    /// the first ``capacity`` lights are marked, and light `n` sets bit `n`. A brush entity passes its own
    /// head node as `root`.
    ///
    /// - Parameters:
    ///   - lights: The frame's dynamic lights, in the order the light records are written.
    ///   - root: The node to start from; a leaf marks nothing.
    ///   - map: The map that holds the nodes, planes and faces.
    mutating func mark(_ lights: [DynamicLight], from root: BSPChild, in map: BSPMap) {
        for (number, light) in lights.prefix(Self.capacity).enumerated() {
            mark(light, bit: 1 << UInt64(number), child: root, map: map)
        }
    }

    /// Marks the faces under `child` that one light reaches, going down both sides of a plane the light is near.
    ///
    /// - Parameters:
    ///   - light: The light to mark.
    ///   - bit: The bit to set in each reached face's word.
    ///   - child: The node to start from; a leaf stops the walk.
    ///   - map: The map that holds the nodes, planes and faces.
    private mutating func mark(_ light: DynamicLight, bit: UInt64, child: BSPChild, map: BSPMap) {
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
