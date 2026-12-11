// SPDX-License-Identifier: GPL-2.0-or-later
// Disk structures from id Software's WinQuake bspfile.h.
import QuakeFoundation

/// What fills a leaf or a clip-hull region. Raw values are the negative codes stored on disk.
public enum BSPContents: Int32, Sendable, CaseIterable {
    case empty = -1
    case solid = -2
    case water = -3
    case slime = -4
    case lava = -5
    case sky = -6
    case origin = -7
    case clip = -8
    case current0 = -9
    case current90 = -10
    case current180 = -11
    case current270 = -12
    case currentUp = -13
    case currentDown = -14

    public var isLiquid: Bool { self == .water || self == .slime || self == .lava }
}

/// A child reference in the rendering tree: another node or a leaf.
public enum BSPChild: Sendable, Hashable {
    case node(Int)
    case leaf(Int)

    /// Non-negative values index `nodes`. Negative value `n` is leaf `-1 - n`.
    init(rawValue: Int) {
        self = rawValue >= 0 ? .node(rawValue) : .leaf(-1 - rawValue)
    }
}

/// A child reference in a collision hull: another clip node, or the contents of an empty or solid region.
public enum ClipChild: Sendable, Hashable {
    case node(Int)
    case contents(BSPContents)
}

/// The three collision hulls WinQuake's tools build for every brush model.
public enum CollisionHull: Int, Sendable, CaseIterable {
    /// A point. Traces use the rendering tree.
    case point = 0
    /// A player-sized box: 32 × 32 × 56 units.
    case player = 1
    /// A large monster box: 64 × 64 × 88 units.
    case large = 2
}

/// How a plane lines up with the axes. Axial planes let point tests read one coordinate instead of a dot product.
public enum PlaneKind: Int32, Sendable, CaseIterable {
    case axialX = 0
    case axialY = 1
    case axialZ = 2
    case mostlyX = 3
    case mostlyY = 4
    case mostlyZ = 5

    /// The axis of an axial plane, or `nil` for a sloped one.
    public var axis: Int? { rawValue < 3 ? Int(rawValue) : nil }
}

public struct BSPBounds: Sendable, Equatable {
    public var minimum: SIMD3<Float>
    public var maximum: SIMD3<Float>

    public init(minimum: SIMD3<Float>, maximum: SIMD3<Float>) {
        self.minimum = minimum
        self.maximum = maximum
    }

    public func contains(_ point: SIMD3<Float>) -> Bool {
        all(point .>= minimum) && all(point .<= maximum)
    }

    public func expanded(by amount: Float) -> BSPBounds {
        BSPBounds(minimum: minimum - amount, maximum: maximum + amount)
    }
}

extension BSPMap {
    public struct Plane: Sendable, Equatable {
        public let normal: SIMD3<Float>
        public let distance: Float
        public let kind: PlaneKind

        /// The signed distance from the plane, computed in the same order as WinQuake's `DotProduct`.
        public func signedDistance(to point: SIMD3<Float>) -> Float {
            if let axis = kind.axis { return point[axis] - distance }
            return dot(point, normal) - distance
        }
    }

    public struct Node: Sendable, Equatable {
        public let planeIndex: Int
        public let front: BSPChild
        public let back: BSPChild
        public let bounds: BSPBounds
        public let faceRange: Range<Int>

        public func child(onBackSide isBack: Bool) -> BSPChild { isBack ? back : front }
    }

    public struct ClipNode: Sendable, Equatable {
        public let planeIndex: Int
        public let front: ClipChild
        public let back: ClipChild

        public func child(onBackSide isBack: Bool) -> ClipChild { isBack ? back : front }
    }

    public struct Leaf: Sendable, Equatable {
        public static let ambientChannelCount = 4

        public let contents: BSPContents
        /// Where this leaf's compressed visibility row starts, or `nil` when every leaf is visible.
        public let visibilityOffset: Int?
        public let bounds: BSPBounds
        public let markSurfaceRange: Range<Int>
        /// Ambient sound levels: water, sky, slime, lava.
        public let ambientLevels: [4 of UInt8]

        public static func == (lhs: Leaf, rhs: Leaf) -> Bool {
            lhs.contents == rhs.contents && lhs.visibilityOffset == rhs.visibilityOffset && lhs.bounds == rhs.bounds
                && lhs.markSurfaceRange == rhs.markSurfaceRange && lhs.ambientLevels.elementsEqual(rhs.ambientLevels)
        }
    }

    public struct Face: Sendable, Equatable {
        public static let maximumLightStyles = 4
        public static let unusedLightStyle: UInt8 = 255

        public let planeIndex: Int
        /// Whether the face is on the back of its plane, so its normal is the plane's reversed.
        public let isOnBackSide: Bool
        public let surfaceEdgeRange: Range<Int>
        public let textureInfoIndex: Int
        /// Four light style slots as stored. The used ones come first; the rest hold `unusedLightStyle`.
        public let lightStyles: [4 of UInt8]
        /// The first light sample in `lighting`, or `nil` for a face with no lightmap.
        public let lightmapOffset: Int?

        /// How many style slots are in use. WinQuake stops at the first unused slot.
        public var lightStyleCount: Int {
            lightStyles.firstIndex { $0 == Self.unusedLightStyle } ?? Self.maximumLightStyles
        }

        public static func == (lhs: Face, rhs: Face) -> Bool {
            lhs.planeIndex == rhs.planeIndex && lhs.isOnBackSide == rhs.isOnBackSide
                && lhs.surfaceEdgeRange == rhs.surfaceEdgeRange && lhs.textureInfoIndex == rhs.textureInfoIndex
                && lhs.lightStyles.elementsEqual(rhs.lightStyles) && lhs.lightmapOffset == rhs.lightmapOffset
        }
    }

    public struct TextureInfo: Sendable, Equatable {
        public struct Flags: OptionSet, Sendable {
            public let rawValue: Int32
            public init(rawValue: Int32) { self.rawValue = rawValue }

            /// Sky and liquid: drawn without a lightmap and never subdivided by lighting.
            public static let special = Flags(rawValue: 1)
        }

        /// The s axis in xyz and its offset in w.
        public let sAxis: SIMD4<Float>
        public let tAxis: SIMD4<Float>
        public let textureIndex: Int
        public let flags: Flags

        /// Texture-space coordinates of a world point, in the same operation order as WinQuake.
        public func textureCoordinates(of point: SIMD3<Float>) -> SIMD2<Float> {
            SIMD2(dot(point, sAxis.xyz) + sAxis.w, dot(point, tAxis.xyz) + tAxis.w)
        }
    }

    public struct Texture: Sendable, Equatable {
        public static let mipLevelCount = 4

        public let name: String
        public let width: Int
        public let height: Int
        /// Four palette-indexed images, each half the size of the one before.
        public let mipLevels: [4 of [UInt8]]
        /// A Half-Life WAD3 texture's own colours, three bytes each; `nil` for Quake's palette.
        public var palette: [UInt8]?

        public var isSky: Bool { name.hasPrefix("sky") }
        public var isLiquid: Bool { name.hasPrefix("*") }

        public static func == (lhs: Texture, rhs: Texture) -> Bool {
            lhs.name == rhs.name && lhs.width == rhs.width && lhs.height == rhs.height
                && lhs.mipLevels.elementsEqual(rhs.mipLevels) && lhs.palette == rhs.palette
        }
    }

    public struct Submodel: Sendable, Equatable {
        /// Bounds as authored. WinQuake grows them by one unit before culling.
        public let bounds: BSPBounds
        public let origin: SIMD3<Float>
        public let pointHullRoot: BSPChild
        /// Roots of the player, large and unused fourth hulls, as stored in `headnode[1...3]`.
        public let clipHullRoots: [3 of ClipChild]
        public let visibleLeafCount: Int
        public let faceRange: Range<Int>

        public var cullingBounds: BSPBounds { bounds.expanded(by: 1) }

        public static func == (lhs: Submodel, rhs: Submodel) -> Bool {
            lhs.bounds == rhs.bounds && lhs.origin == rhs.origin && lhs.pointHullRoot == rhs.pointHullRoot
                && lhs.clipHullRoots.elementsEqual(rhs.clipHullRoots) && lhs.visibleLeafCount == rhs.visibleLeafCount
                && lhs.faceRange == rhs.faceRange
        }
    }

    public struct Entity: Sendable, Equatable {
        public struct Field: Sendable, Equatable {
            public let key: String
            public let value: String

            public init(key: String, value: String) {
                self.key = key
                self.value = value
            }
        }

        /// Fields in file order. A key may repeat. The last value wins, as in WinQuake.
        public let fields: [Field]

        public init(fields: [Field]) {
            self.fields = fields
        }

        public subscript(key: String) -> String? {
            fields.last { $0.key == key }?.value
        }

        public var className: String? { self["classname"] }
    }

    /// Where a face's lightmap sits in texture space, from WinQuake's `CalcSurfaceExtents`.
    public struct SurfaceExtents: Sendable, Equatable {
        /// The texture coordinate of the lightmap's first sample, a multiple of 16.
        public let textureMinimum: SIMD2<Int>
        /// The span in texture units, a multiple of 16.
        public let size: SIMD2<Int>

        /// Lightmap samples along each axis: one every 16 texels, inclusive of both ends.
        public var sampleCount: SIMD2<Int> { (size &>> 4) &+ 1 }
    }
}

/// The dot product in C's left-to-right order. `simd_dot` may reassociate and change the last bit.
@inline(__always)
func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
    a.x * b.x + a.y * b.y + a.z * b.z
}

extension SIMD4 {
    var xyz: SIMD3<Scalar> { SIMD3(x, y, z) }
}
