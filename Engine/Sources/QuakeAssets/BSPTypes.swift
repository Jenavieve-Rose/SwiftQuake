// SPDX-License-Identifier: GPL-2.0-or-later
// Disk structures from id Software's WinQuake bspfile.h.
import QuakeFoundation

/// What fills a leaf or a clip-hull region.
///
/// These are WinQuake's `CONTENTS_*` constants (`bspfile.h`), and the raw values are the negative codes stored
/// on disk. Every ``BSPMap/Leaf`` has one, and a collision hull's leaves are one of these directly (see
/// ``ClipChild/contents(_:)``). Point tests such as ``BSPMap/contents(at:model:hull:)`` return the value of
/// the region a point is in.
///
/// ```swift
/// if leaf.contents == .water { /* the camera is underwater */ }
/// ```
public enum BSPContents: Int32, Sendable, CaseIterable {
    /// Open space that a player or monster can move through.
    case empty = -1

    /// Solid rock.
    case solid = -2

    /// Water.
    case water = -3

    /// Slime.
    case slime = -4

    /// Lava.
    case lava = -5

    /// Sky, which counts as solid for movement.
    case sky = -6

    /// The origin brush of a brush model, which the map tools use to place the model's origin.
    case origin = -7

    /// An invisible brush that blocks movement.
    case clip = -8

    /// A current that pushes things towards angle 0 degrees.
    case current0 = -9

    /// A current that pushes things towards angle 90 degrees.
    case current90 = -10

    /// A current that pushes things towards angle 180 degrees.
    case current180 = -11

    /// A current that pushes things towards angle 270 degrees.
    case current270 = -12

    /// A current that pushes things upwards.
    case currentUp = -13

    /// A current that pushes things downwards.
    case currentDown = -14
}

/// A child reference in the rendering tree: another node or a leaf.
///
/// On disk each child of a ``BSPMap/Node`` is one number that stands for either a node or a leaf. This type
/// holds the decoded form, so that walking the tree doesn't need to tell them apart again. How the number is
/// read depends on the map's ``BSPFormat``: the BSP2 formats and a model's root store a signed 32-bit number,
/// which ``init(rawValue:)`` decodes, and version 29 nodes store 16 bits, which
/// ``BSPMap/readNode(_:format:nodeCount:)`` reads as vkQuake does so that a map can have more than 32,768
/// nodes.
///
/// ```swift
/// switch node.child(onBackSide: plane.signedDistance(to: point) < 0) {
/// case .node(let index): current = nodes[index]
/// case .leaf(let index): return leaves[index]
/// }
/// ```
public enum BSPChild: Sendable, Hashable {
    /// The index of a node in ``BSPMap/nodes``.
    case node(Int)

    /// The index of a leaf in ``BSPMap/leaves``.
    case leaf(Int)

    /// Creates a child from a signed number stored on disk.
    ///
    /// Non-negative values index `nodes`. Negative value `n` is leaf `-1 - n`. The children of a BSP2 node and
    /// a model's ``BSPMap/Submodel/pointHullRoot`` are stored this way; a version 29 node's children aren't
    /// decoded here.
    ///
    /// - Parameter rawValue: The stored child number.
    init(rawValue: Int) {
        self = rawValue >= 0 ? .node(rawValue) : .leaf(-1 - rawValue)
    }
}

/// A child reference in a collision hull: another clip node, or the contents of an empty or solid region.
///
/// Collision hulls have no leaves. A branch of the tree ends in the contents of the region it describes, so
/// a point test finishes without a leaf lookup.
///
/// ```swift
/// switch clipNode.child(onBackSide: back) {
/// case .node(let index): current = clipNodes[index]
/// case .contents(let contents): return contents
/// }
/// ```
public enum ClipChild: Sendable, Hashable {
    /// The index of a clip node in ``BSPMap/clipNodes``.
    case node(Int)

    /// What fills the region the branch ends in.
    case contents(BSPContents)
}

/// The three collision hulls WinQuake's tools build for every brush model.
///
/// A hull is a copy of a model's tree that is already grown by the size of a box, so a moving box can be
/// tested as a single point. A hull's raw value picks its root: the point hull starts at
/// ``BSPMap/Submodel/pointHullRoot`` and the others at ``BSPMap/Submodel/clipHullRoots``.
///
/// ```swift
/// let contents = try map.contents(at: origin, hull: .player)
/// ```
public enum CollisionHull: Int, Sendable, CaseIterable {
    /// A point, whose traces use the rendering tree.
    case point = 0

    /// A player-sized box: 32 × 32 × 56 units.
    case player = 1

    /// A large monster box: 64 × 64 × 88 units.
    case large = 2
}

/// How a plane lines up with the axes.
///
/// Axial planes let point tests read one coordinate instead of computing a dot product. The cases are
/// WinQuake's `PLANE_X` to `PLANE_ANYZ` (`bspfile.h`), and the raw value is the one stored in the map. Only
/// the axial kinds are used by ``BSPMap/Plane/signedDistance(to:)``; the "mostly" kinds say which axis the
/// normal is closest to, but the plane is still sloped.
public enum PlaneKind: Int32, Sendable, CaseIterable {
    /// A plane whose normal is the x axis.
    case axialX = 0

    /// A plane whose normal is the y axis.
    case axialY = 1

    /// A plane whose normal is the z axis.
    case axialZ = 2

    /// A sloped plane whose normal is closest to the x axis.
    case mostlyX = 3

    /// A sloped plane whose normal is closest to the y axis.
    case mostlyY = 4

    /// A sloped plane whose normal is closest to the z axis.
    case mostlyZ = 5

    /// The axis of an axial plane, or `nil` for a sloped one.
    public var axis: Int? { rawValue < 3 ? Int(rawValue) : nil }
}

/// An axis-aligned box, given by its lowest and highest corners.
///
/// Nodes and leaves store their bounds as 16-bit whole numbers in version 29 and `2PSB` maps, which are
/// converted to `Float` when the map loads, and as `Float` in `BSP2` maps (see ``BSPFormat``). A submodel's
/// bounds are stored as `Float` in every format. All values are in world units.
///
/// ```swift
/// let bounds = BSPBounds(minimum: [-16, -16, 0], maximum: [16, 16, 56])
/// bounds.contains([0, 0, 28])  // true
/// ```
public struct BSPBounds: Sendable, Equatable {
    /// The corner with the lowest x, y and z.
    public var minimum: SIMD3<Float>

    /// The corner with the highest x, y and z.
    public var maximum: SIMD3<Float>

    /// Creates a box from two opposite corners.
    ///
    /// - Parameters:
    ///   - minimum: The corner with the lowest x, y and z.
    ///   - maximum: The corner with the highest x, y and z.
    public init(minimum: SIMD3<Float>, maximum: SIMD3<Float>) {
        self.minimum = minimum
        self.maximum = maximum
    }

    /// Returns `true` if `point` is inside the box or on its surface; otherwise, `false`.
    ///
    /// - Parameter point: The position to test, in world units.
    /// - Returns: Whether every coordinate of `point` lies between the box's corners, inclusive.
    public func contains(_ point: SIMD3<Float>) -> Bool {
        all(point .>= minimum) && all(point .<= maximum)
    }

    /// Returns a box that is larger than this one by `amount` on every side.
    ///
    /// - Parameter amount: The distance to move each face of the box outwards, in world units.
    /// - Returns: A box whose corners are `amount` further out on each axis. A negative `amount` shrinks it.
    public func expanded(by amount: Float) -> BSPBounds {
        BSPBounds(minimum: minimum - amount, maximum: maximum + amount)
    }
}

extension BSPMap {
    /// A plane that splits space in two, from WinQuake's `dplane_t`.
    ///
    /// Nodes, clip nodes and faces refer to planes by their index in ``BSPMap/planes``. The side a point is on
    /// decides which child a tree walk follows.
    ///
    /// ```swift
    /// let plane = map.planes[node.planeIndex]
    /// let isBack = plane.signedDistance(to: point) < 0
    /// ```
    public struct Plane: Sendable, Equatable {
        /// The plane's unit normal, which points to the front side.
        public let normal: SIMD3<Float>

        /// How far the plane is from the origin along ``normal``, in world units.
        public let distance: Float

        /// Whether the normal is one of the axes, which lets point tests skip the dot product.
        public let kind: PlaneKind

        /// Returns the signed distance from the plane to `point`, computed in the same order as WinQuake's
        /// `DotProduct`.
        ///
        /// For an axial plane the result is the point's coordinate on that axis minus ``distance``; for any
        /// other plane it is the dot product with ``normal`` minus ``distance``.
        ///
        /// - Parameter point: The position to measure from, in world units.
        /// - Returns: A positive value in front of the plane, a negative value behind it, and 0 on it.
        public func signedDistance(to point: SIMD3<Float>) -> Float {
            if let axis = kind.axis { return point[axis] - distance }
            return dot(point, normal) - distance
        }
    }

    /// An inner node of the rendering tree, from WinQuake's `dnode_t`.
    ///
    /// Each node splits space with a plane and has a child for each side. Walking from a model's root down to a
    /// leaf finds the region a point is in, and the bounds let the renderer skip whole branches. The BSP2
    /// formats store wider records (vkQuake's `dl1node_t` and `dl2node_t`), which decode into the same type.
    ///
    /// ```swift
    /// let node = map.nodes[index]
    /// let isBack = map.planes[node.planeIndex].signedDistance(to: point) < 0
    /// let next = node.child(onBackSide: isBack)
    /// ```
    public struct Node: Sendable, Equatable {
        /// The index of the node's splitting plane in ``BSPMap/planes``.
        public let planeIndex: Int

        /// The child on the side the plane's normal points to.
        public let front: BSPChild

        /// The child on the opposite side.
        public let back: BSPChild

        /// The box that holds everything below the node, in world units.
        public let bounds: BSPBounds

        /// The faces that lie in the node's plane, as a range of indices into ``BSPMap/faces``.
        public let faceRange: Range<Int>

        /// Returns the child on one side of the node's plane.
        ///
        /// - Parameter isBack: Whether the point being followed is behind the plane.
        /// - Returns: ``back`` if `isBack` is `true`; otherwise, ``front``.
        public func child(onBackSide isBack: Bool) -> BSPChild { isBack ? back : front }
    }

    /// An inner node of a collision hull, from WinQuake's `dclipnode_t`.
    ///
    /// Clip nodes are like ``Node`` values but smaller: they have no bounds or faces, and a branch ends in
    /// ``BSPContents`` instead of a leaf. The tree is shared by the player and large hulls; the hull's root
    /// decides which one a walk uses (see ``CollisionHull``). The BSP2 formats store wider records (vkQuake's
    /// `dlclipnode_t`), which decode into the same type.
    ///
    /// ```swift
    /// let node = map.clipNodes[index]
    /// let next = node.child(onBackSide: map.planes[node.planeIndex].signedDistance(to: point) < 0)
    /// ```
    public struct ClipNode: Sendable, Equatable {
        /// The index of the node's splitting plane in ``BSPMap/planes``.
        public let planeIndex: Int

        /// The child on the side the plane's normal points to.
        public let front: ClipChild

        /// The child on the opposite side.
        public let back: ClipChild

        /// Returns the child on one side of the node's plane.
        ///
        /// - Parameter isBack: Whether the point being followed is behind the plane.
        /// - Returns: ``back`` if `isBack` is `true`; otherwise, ``front``.
        public func child(onBackSide isBack: Bool) -> ClipChild { isBack ? back : front }
    }

    /// A region at the bottom of the rendering tree, from WinQuake's `dleaf_t`.
    ///
    /// A leaf says what fills the region, which faces are visible from it, which other leaves can be seen from
    /// it, and how loud the ambient sounds are there. The BSP2 formats store wider records (vkQuake's
    /// `dl1leaf_t` and `dl2leaf_t`), which decode into the same type. Under the extended profile a `.vis`
    /// sidecar replaces a version 29 map's leaves as well as its visibility rows (see ``BSPSidecars``).
    ///
    /// ```swift
    /// let leaf = map.leaves[index]
    /// let underwater = leaf.contents == .water
    /// let faces = leaf.markSurfaceRange
    /// ```
    public struct Leaf: Sendable, Equatable {

        /// What fills the region.
        public let contents: BSPContents

        /// Where this leaf's compressed visibility row starts, or `nil` when every leaf is visible.
        public let visibilityOffset: Int?

        /// The box that holds the leaf, in world units.
        public let bounds: BSPBounds

        /// The leaf's faces, as a range of indices into ``BSPMap/markSurfaces``.
        ///
        /// Each mark surface is the index of a face in ``BSPMap/faces``.
        public let markSurfaceRange: Range<Int>

        /// Ambient sound levels: water, sky, slime, lava.
        public let ambientLevels: [4 of UInt8]

        public static func == (lhs: Leaf, rhs: Leaf) -> Bool {
            lhs.contents == rhs.contents && lhs.visibilityOffset == rhs.visibilityOffset && lhs.bounds == rhs.bounds
                && lhs.markSurfaceRange == rhs.markSurfaceRange && lhs.ambientLevels.elementsEqual(rhs.ambientLevels)
        }
    }

    /// A surface of a brush model, from WinQuake's `dface_t`.
    ///
    /// A face is a flat polygon: its outline is a run of edges, its texture comes from a ``TextureInfo``, and
    /// its light from up to four lightmaps, each scaled by a light style. The BSP2 formats store wider records
    /// (vkQuake's `dlface_t`), which decode into the same type.
    ///
    /// ```swift
    /// let face = map.faces[index]
    /// let info = map.textureInfo[face.textureInfoIndex]
    /// let styles = face.lightStyles.prefix(face.lightStyleCount)
    /// ```
    public struct Face: Sendable, Equatable {
        /// The most lightmaps a face can have.
        public static let maximumLightStyles = 4

        /// The style stored in a slot the face doesn't use.
        public static let unusedLightStyle: UInt8 = 255

        /// The index of the face's plane in ``BSPMap/planes``.
        public let planeIndex: Int

        /// A Boolean value that indicates whether the face is on the back of its plane, so its normal is the
        /// plane's reversed.
        public let isOnBackSide: Bool

        /// The face's outline, as a range of indices into ``BSPMap/surfaceEdges``.
        ///
        /// Each surface edge names an edge and the direction to walk it. The classic profile refuses a map
        /// with a face of fewer than three edges. The extended profile keeps such a face, which draws nothing,
        /// as vkQuake does, so the range can be shorter or empty.
        public let surfaceEdgeRange: Range<Int>

        /// The index of the face's texture mapping in ``BSPMap/textureInfo``.
        public let textureInfoIndex: Int

        /// The face's four light style slots, each a style number from 0 to 63 or ``unusedLightStyle``.
        ///
        /// The used slots come first; those after the first ``unusedLightStyle`` are ignored. Under the classic
        /// profile the slots are as stored, and a map with a used style past 63 is refused. Under the extended
        /// profile such a style has become style 0, as in vkQuake's `Mod_LoadFaces`.
        public let lightStyles: [4 of UInt8]

        /// The index of the face's first light sample in ``BSPMap/lighting``, or `nil` for a face with no lightmap.
        ///
        /// A `.lit` sidecar's samples for the face start at three times this index in
        /// ``BSPMap/colouredLighting``.
        public let lightmapOffset: Int?

        /// The number of style slots in use, from 0 to 4.
        ///
        /// Slots are counted up to the first unused one, where WinQuake stops.
        ///
        /// - Complexity: O(1), because there are at most four slots.
        public var lightStyleCount: Int {
            lightStyles.firstIndex { $0 == Self.unusedLightStyle } ?? Self.maximumLightStyles
        }

        public static func == (lhs: Face, rhs: Face) -> Bool {
            lhs.planeIndex == rhs.planeIndex && lhs.isOnBackSide == rhs.isOnBackSide
                && lhs.surfaceEdgeRange == rhs.surfaceEdgeRange && lhs.textureInfoIndex == rhs.textureInfoIndex
                && lhs.lightStyles.elementsEqual(rhs.lightStyles) && lhs.lightmapOffset == rhs.lightmapOffset
        }
    }

    /// How a texture is laid onto faces, from WinQuake's `texinfo_t`.
    ///
    /// Two axes turn a world position into texel coordinates. Many faces can share one record.
    ///
    /// ```swift
    /// let info = map.textureInfo[face.textureInfoIndex]
    /// let texel = info.textureCoordinates(of: vertex)
    /// ```
    public struct TextureInfo: Sendable, Equatable {
        /// The properties of a texture mapping.
        ///
        /// Only ``special`` is defined. The raw value is the flag word stored in the map.
        ///
        /// ```swift
        /// if info.flags.contains(.special) { /* no lightmap */ }
        /// ```
        public struct Flags: OptionSet, Sendable {
            /// The flags as stored in the map.
            public let rawValue: Int32

            /// Creates flags from the stored value.
            ///
            /// - Parameter rawValue: The stored flag bits.
            public init(rawValue: Int32) { self.rawValue = rawValue }

            /// Sky and liquid: drawn without a lightmap and never subdivided by lighting.
            public static let special = Flags(rawValue: 1)
        }

        /// The s axis in xyz and its offset in w.
        public let sAxis: SIMD4<Float>

        /// The t axis in xyz and its offset in w.
        public let tAxis: SIMD4<Float>

        /// The index of the texture in ``BSPMap/textures``.
        ///
        /// The classic profile refuses a map whose index is out of range, unless the map has no textures at all.
        /// The extended profile keeps any value, because vkQuake uses a stand-in texture for a missing one
        /// (`Mod_LoadTexinfo`). Check the index before using it.
        public let textureIndex: Int

        /// The properties of the mapping.
        public let flags: Flags

        /// Returns the texture-space coordinates of a world point, computed in the same order as in WinQuake.
        ///
        /// - Parameter point: A position in the model's space, in world units.
        /// - Returns: The horizontal (s) and vertical (t) texel of `point`, in texels of the largest mip level
        ///   and not wrapped to the texture's size.
        public func textureCoordinates(of point: SIMD3<Float>) -> SIMD2<Float> {
            SIMD2(dot(point, sAxis.xyz) + sAxis.w, dot(point, tAxis.xyz) + tAxis.w)
        }
    }

    /// A wall texture from the map's texture lump or one of its texture WADs, with its four mip levels.
    ///
    /// The pixels are palette indices, not colours. They index the game's palette, or the texture's own
    /// ``palette`` when it has one. ``TextureInfo/textureIndex`` selects a texture for a face.
    ///
    /// The classic profile reads every texture from the map and refuses a size that isn't a multiple of 16, as
    /// WinQuake does. The extended profile follows vkQuake: it accepts other sizes and takes a texture whose
    /// first mip offset is 0 from the WADs the level names (see ``ExternalWAD``).
    ///
    /// ```swift
    /// guard map.textures.indices.contains(info.textureIndex),
    ///     let texture = map.textures[info.textureIndex]
    /// else { return }
    /// let largest = texture.mipLevels[0]  // width * height palette indices
    /// ```
    public struct Texture: Sendable, Equatable {
        /// The number of mip levels in every texture.
        public static let mipLevelCount = 4

        /// The texture's name, at most 16 bytes on disk.
        ///
        /// A leading `*` marks liquid and a leading `sky` marks sky.
        public let name: String

        /// The width of the largest mip level, in texels.
        public let width: Int

        /// The height of the largest mip level, in texels.
        public let height: Int

        /// Four palette-indexed images, each half the size of the one before.
        ///
        /// Each is stored row by row, and level `n` is ``width`` and ``height`` shifted right by `n`, but never
        /// less than 1. Under the extended profile a smaller level that the file doesn't hold whole is made by
        /// taking every `2^n`-th texel of the largest.
        public let mipLevels: [4 of [UInt8]]

        /// A Half-Life WAD3 texture's own colours, or `nil` for a texture that uses Quake's palette.
        ///
        /// The colours are three bytes each, in the order of the palette indices. The number of colours is the
        /// one stored in the WAD after the texels, so it can be other than 256. Only the extended profile reads
        /// WADs, so this is always `nil` under the classic profile.
        public var palette: [UInt8]?

        public static func == (lhs: Texture, rhs: Texture) -> Bool {
            lhs.name == rhs.name && lhs.width == rhs.width && lhs.height == rhs.height
                && lhs.mipLevels.elementsEqual(rhs.mipLevels) && lhs.palette == rhs.palette
        }
    }

    /// A brush model of the map, from WinQuake's `dmodel_t`.
    ///
    /// Model 0 is the level itself. The others are doors, platforms, buttons and triggers, which entities refer
    /// to as `*1`, `*2` and so on. Each has its own trees for rendering and collision.
    ///
    /// ```swift
    /// let world = map.submodels[0]
    /// let faces = world.faceRange
    /// ```
    public struct Submodel: Sendable, Equatable {
        /// The model's bounds as stored in the map, in world units.
        ///
        /// WinQuake grows them by one unit before culling (see ``cullingBounds``).
        public let bounds: BSPBounds

        /// The model's origin, in world units.
        public let origin: SIMD3<Float>

        /// The root of the model's rendering tree, which the point hull also uses.
        public let pointHullRoot: BSPChild

        /// Roots of the player, large and unused fourth hulls, as stored in `headnode[1...3]`.
        public let clipHullRoots: [3 of ClipChild]

        /// The number of leaves that visibility rows cover, which sets how long a row is.
        public let visibleLeafCount: Int

        /// The model's faces, as a range of indices into ``BSPMap/faces``.
        public let faceRange: Range<Int>

        /// The bounds as WinQuake culls them: ``bounds`` grown by one unit on every side.
        public var cullingBounds: BSPBounds { bounds.expanded(by: 1) }

        public static func == (lhs: Submodel, rhs: Submodel) -> Bool {
            lhs.bounds == rhs.bounds && lhs.origin == rhs.origin && lhs.pointHullRoot == rhs.pointHullRoot
                && lhs.clipHullRoots.elementsEqual(rhs.clipHullRoots) && lhs.visibleLeafCount == rhs.visibleLeafCount
                && lhs.faceRange == rhs.faceRange
        }
    }

    /// One entity from the map's entity text: a list of key and value strings.
    ///
    /// Values are always text. The game turns them into numbers and vectors when it spawns the entity, as
    /// WinQuake's `ED_ParseEdict` does. The first entity is the world. Quake's text is 8-bit, so each Unicode
    /// scalar of a key or value stands for one byte of the file, from 0 to 255.
    ///
    /// ```swift
    /// let entities = try BSPMap.Entity.blocks(in: text, file: "e1m1.bsp")
    /// let name = entities[0].className  // "worldspawn"
    /// ```
    public struct Entity: Sendable, Equatable {
        /// A key and its value.
        ///
        /// Both are text, as they appear between quotes in the entity lump.
        ///
        /// ```swift
        /// let field = BSPMap.Entity.Field(key: "classname", value: "worldspawn")
        /// ```
        public struct Field: Sendable, Equatable {
            /// The field's name, such as `classname` or `origin`.
            public let key: String

            /// The field's value, as the text between the quotes.
            public let value: String

            /// Creates a field.
            ///
            /// - Parameters:
            ///   - key: The field's name.
            ///   - value: The field's value as text.
            public init(key: String, value: String) {
                self.key = key
                self.value = value
            }
        }

        /// The entity's fields, in file order.
        ///
        /// A key may repeat. The last value wins, as in WinQuake.
        public let fields: [Field]

        /// Creates an entity from its fields.
        ///
        /// - Parameter fields: The fields in file order.
        public init(fields: [Field]) {
            self.fields = fields
        }

        /// Accesses the value of the field named `key`.
        ///
        /// - Parameter key: The field's name.
        /// - Returns: The value of the last field with that key, or `nil` if there is none.
        public subscript(key: String) -> String? {
            fields.last { $0.key == key }?.value
        }

        /// The entity's `classname` field, or `nil` if it has none.
        public var className: String? { self["classname"] }
    }

    /// Where a face's lightmap sits in texture space, from WinQuake's `CalcSurfaceExtents`.
    ///
    /// The loader computes one for each face and checks that its samples lie inside the lighting lump. The
    /// lightmap has one sample every 16 texels. The texture coordinates are computed in single precision under
    /// the classic profile, as in WinQuake, and in double precision under the extended profile, as in vkQuake,
    /// so the two can differ for the same face.
    ///
    /// ```swift
    /// let extents = map.surfaceExtents[faceIndex]
    /// let samples = extents.sampleCount.x * extents.sampleCount.y
    /// ```
    public struct SurfaceExtents: Sendable, Equatable {
        /// The texture coordinate of the lightmap's first sample, a multiple of 16.
        public let textureMinimum: SIMD2<Int>

        /// The lightmap's span in texels, a multiple of 16.
        ///
        /// Each axis is at most ``BSPMap/surfaceExtentLimit``: 256 under the classic profile and 2,000 under
        /// the extended one. A face with the ``BSPMap/TextureInfo/Flags/special`` flag has no limit.
        public let size: SIMD2<Int>

        /// Lightmap samples along each axis: one every 16 texels, inclusive of both ends.
        public var sampleCount: SIMD2<Int> { (size &>> 4) &+ 1 }
    }
}

/// Returns the dot product of two vectors, computed in C's left-to-right order.
///
/// `simd_dot` may reassociate the sum and change the last bit.
///
/// - Parameters:
///   - a: The first vector.
///   - b: The second vector.
/// - Returns: `a.x * b.x + a.y * b.y + a.z * b.z`, evaluated left to right.
@inline(__always)
func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
    a.x * b.x + a.y * b.y + a.z * b.z
}

extension SIMD4 {
    /// The first three components as a three-component vector.
    var xyz: SIMD3<Scalar> { SIMD3(x, y, z) }
}
