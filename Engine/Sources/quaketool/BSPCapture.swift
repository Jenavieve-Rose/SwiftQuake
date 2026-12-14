// SPDX-License-Identifier: GPL-2.0-or-later
// The Swift side of the `bsp` mode in Reference/vkquake/capture_vk.c (2.0 test T12.2). Both write, for each map, a
// header line and one line per lump: its record count and an FNV-1a hash of its records in a canonical form that
// either engine can rebuild from its loaded model. Indices are 32-bit, floats are their bits, a node child is the
// node number or -1 - leaf, a clip child is the node number or the contents, and a missing offset is -1.
// Two records follow vkQuake's loaded form rather than the file's: submodel bounds are spread by one unit, as both
// engines spread them (vkQuake at load, SwiftQuake in `Submodel.cullingBounds`), and a visibility offset of 0 into an
// empty visibility lump is -1, because vkQuake's pointer for it is NULL.
import Foundation
import QuakeAssets
import QuakeFoundation

/// The `bsp` capture of one map: a table of every lump's record count and a hash of its records.
///
/// ``capture(path:files:)`` loads a map and builds a value of this type to record it. The record methods feed
/// each lump's fields, in a canonical byte order that vkQuake's capture program reproduces, into an FNV-1a
/// hash, and ``lines`` collects one `name`, `count`, `hash` line for each lump.
///
/// ```swift
/// let table = BSPCapture.capture(path: "maps/start.bsp", files: files)
/// ```
struct BSPCapture {
    /// The FNV-1a hash of the lump being recorded; it starts at the 64-bit offset basis.
    private var hash: UInt64 = 0xcbf2_9ce4_8422_2325

    /// The finished lines for the lumps recorded so far, each ending in a newline.
    private var lines: [String] = []

    /// Returns the capture of one map, or one line saying why it didn't load.
    ///
    /// The map is loaded under the extended profile as a brush model, as vkQuake's capture does. The load time
    /// and any sidecar notes go to standard error.
    ///
    /// - Parameters:
    ///   - path: The map's path under the game folders, such as `maps/start.bsp`.
    ///   - files: The game's search path.
    /// - Returns: A `map` header line followed by one line for each lump, or a single `failed` line with the
    ///   error.
    static func capture(path: String, files: GameFileSystem) -> String {
        do {
            let start = ContinuousClock.now
            let file = try files.file(path)
            // vkQuake's capture loads each map as a brush model, not as the spawned level, so no `.vis` applies; it
            // names each as the server's model, so the WADs its worldspawn names are read.
            let map = try BSPMap(
                data: file.contents, file: path, source: file.source, profile: .extended,
                sidecars: files.sidecars(forMap: file, isLevel: false, readsWads: true))
            let seconds = (ContinuousClock.now - start) / .seconds(1)
            var capture = BSPCapture()
            capture.record(map)
            FileHandle.standardError.write(Data("\(path)\t\(String(format: "%.3f", seconds)) s\n".utf8))
            for note in map.sidecarNotes { FileHandle.standardError.write(Data("\(path)\tsidecar\t\(note)\n".utf8)) }
            return "map\t\(path)\t\(map.format.rawValue)\n" + capture.lines.joined()
        } catch {
            return "map\t\(path)\tfailed\t\(error)\n"
        }
    }

    /// Records one lump: resets the hash, lets `body` feed it, then appends the lump's line.
    ///
    /// - Parameters:
    ///   - name: The lump's name as vkQuake's capture writes it.
    ///   - count: The number of records in the lump.
    ///   - body: Called once with this capture, to hash each record's fields.
    private mutating func lump(_ name: String, _ count: Int, _ body: (inout BSPCapture) -> Void) {
        hash = 0xcbf2_9ce4_8422_2325
        body(&self)
        lines.append("\(name)\t\(count)\t\(String(hash, radix: 16))\n")
    }

    /// Adds a byte to the hash.
    ///
    /// - Parameter value: The byte.
    private mutating func byte(_ value: UInt8) { hash = (hash ^ UInt64(value)) &* 1_099_511_628_211 }

    /// Adds a 32-bit integer to the hash, low byte first.
    ///
    /// - Parameter value: The integer; only its low 32 bits are used.
    private mutating func int(_ value: Int) {
        let bits = UInt32(truncatingIfNeeded: value)
        for shift in stride(from: 0, to: 32, by: 8) { byte(UInt8(truncatingIfNeeded: bits >> UInt32(shift))) }
    }
    /// Adds a float to the hash as its 32 bits.
    ///
    /// - Parameter value: The float.
    private mutating func float(_ value: Float) { int(Int(value.bitPattern)) }
    /// Adds a vector to the hash as three floats.
    ///
    /// - Parameter value: The vector.
    private mutating func vector(_ value: SIMD3<Float>) { for axis in 0..<3 { float(value[axis]) } }
    /// Adds a bounding box to the hash: its minimum, then its maximum.
    ///
    /// - Parameter value: The bounding box.
    private mutating func bounds(_ value: BSPBounds) {
        vector(value.minimum)
        vector(value.maximum)
    }
    /// Adds a node's child to the hash: the node number, or -1 minus the leaf number.
    ///
    /// - Parameter child: The child of a drawing node.
    private mutating func child(_ child: BSPChild) {
        switch child {
        case .node(let index): int(index)
        case .leaf(let index): int(-1 - index)
        }
    }
    /// Adds a clip node's child to the hash: the node number, or the leaf's contents value.
    ///
    /// - Parameter child: The child of a clip node.
    private mutating func child(_ child: ClipChild) {
        switch child {
        case .node(let index): int(index)
        case .contents(let contents): int(Int(contents.rawValue))
        }
    }

    /// Records every lump of a map, in the order vkQuake's capture writes them.
    ///
    /// The lighting lump is recorded as RGB samples: a `.lit` sidecar's when one was accepted, otherwise the
    /// mono lump with each sample repeated three times.
    ///
    /// - Parameter map: The loaded map.
    private mutating func record(_ map: BSPMap) {
        lump("planes", map.planes.count) { capture in
            for plane in map.planes {
                capture.vector(plane.normal)
                capture.float(plane.distance)
                capture.int(Int(plane.kind.rawValue))
            }
        }
        lump("vertices", map.vertices.count) { capture in for vertex in map.vertices { capture.vector(vertex) } }
        lump("edges", map.edges.count) { capture in
            for edge in map.edges {
                capture.int(edge.x)
                capture.int(edge.y)
            }
        }
        lump("surfedges", map.surfaceEdges.count) { capture in for edge in map.surfaceEdges { capture.int(edge) } }
        lump("marksurfaces", map.markSurfaces.count) { capture in for face in map.markSurfaces { capture.int(face) } }
        recordTextures(map)
        recordFaces(map)
        recordTrees(map)
        lump("visibility", map.visibility.count) { capture in for value in map.visibility { capture.byte(value) } }
        // The RGB samples a renderer would use: the `.lit` sidecar's when one was accepted, else the mono lump
        // with each sample repeated three times, as vkQuake expands it (T12.4).
        let rgb = map.colouredLighting ?? map.lighting.flatMap { [$0, $0, $0] }
        lump("lighting", rgb.count) { capture in for value in rgb { capture.byte(value) } }
    }

    /// Records the `textures`, `texels` and `texinfo` lumps.
    ///
    /// - Parameter map: The loaded map.
    private mutating func recordTextures(_ map: BSPMap) {
        lump("textures", map.textures.count) { capture in
            for texture in map.textures {
                guard let texture else {
                    capture.int(-1)
                    continue
                }
                for byte in texture.name.utf8.prefix(15) { capture.byte(byte) }
                capture.byte(0)
                capture.int(texture.width)
                capture.int(texture.height)
            }
        }
        lump("texels", map.textures.count) { capture in
            for texture in map.textures {
                guard let texture else {
                    capture.int(-1)
                    continue
                }
                for byte in texture.mipLevels[0] { capture.byte(byte) }
                if let palette = texture.palette {
                    capture.int(palette.count / 3)
                    for byte in palette { capture.byte(byte) }
                }
            }
        }
        lump("texinfo", map.textureInfo.count) { capture in
            for info in map.textureInfo {
                for axis in [info.sAxis, info.tAxis] { for index in 0..<4 { capture.float(axis[index]) } }
                let found = map.textures.indices.contains(info.textureIndex) && map.textures[info.textureIndex] != nil
                capture.int(found ? info.textureIndex : -1)
                capture.int(Int(info.flags.rawValue & 1))
            }
        }
    }

    /// Records the `faces` and `extents` lumps.
    ///
    /// - Parameter map: The loaded map.
    private mutating func recordFaces(_ map: BSPMap) {
        lump("faces", map.faces.count) { capture in
            for face in map.faces {
                capture.int(face.planeIndex)
                capture.int(face.isOnBackSide ? 1 : 0)
                capture.int(face.surfaceEdgeRange.lowerBound)
                capture.int(face.surfaceEdgeRange.count)
                capture.int(face.textureInfoIndex)
                for slot in 0..<4 { capture.byte(face.lightStyles[slot]) }
                capture.int(face.lightmapOffset ?? -1)
            }
        }
        lump("extents", map.surfaceExtents.count) { capture in
            for extents in map.surfaceExtents {
                // vkQuake keeps these as shorts and wraps past 32,767; SwiftQuake keeps them whole (decision
                // D-31), so the capture compares the low 16 bits.
                for value in [extents.textureMinimum.x, extents.textureMinimum.y, extents.size.x, extents.size.y] {
                    capture.int(Int(Int16(truncatingIfNeeded: value)))
                }
            }
        }
    }

    /// Records the `nodes`, `leaves`, `clipnodes` and `models` lumps.
    ///
    /// - Parameter map: The loaded map.
    private mutating func recordTrees(_ map: BSPMap) {
        lump("nodes", map.nodes.count) { capture in
            for node in map.nodes {
                capture.int(node.planeIndex)
                capture.child(node.front)
                capture.child(node.back)
                capture.bounds(node.bounds)
                capture.int(node.faceRange.lowerBound)
                capture.int(node.faceRange.count)
            }
        }
        lump("leaves", map.leaves.count) { capture in
            for leaf in map.leaves {
                capture.int(Int(leaf.contents.rawValue))
                let offset = map.visibility.isEmpty && leaf.visibilityOffset == 0 ? nil : leaf.visibilityOffset
                capture.int(offset ?? -1)
                capture.bounds(leaf.bounds)
                capture.int(leaf.markSurfaceRange.lowerBound)
                capture.int(leaf.markSurfaceRange.count)
                for channel in 0..<4 { capture.byte(leaf.ambientLevels[channel]) }
            }
        }
        lump("clipnodes", map.clipNodes.count) { capture in
            for node in map.clipNodes {
                capture.int(node.planeIndex)
                capture.child(node.front)
                capture.child(node.back)
            }
        }
        lump("models", map.submodels.count) { capture in
            for model in map.submodels {
                capture.bounds(model.cullingBounds)
                capture.vector(model.origin)
                capture.child(model.pointHullRoot)
                for hull in 0..<3 { capture.child(model.clipHullRoots[hull]) }
                capture.int(model.visibleLeafCount)
                capture.int(model.faceRange.lowerBound)
                capture.int(model.faceRange.count)
            }
        }
    }
}
