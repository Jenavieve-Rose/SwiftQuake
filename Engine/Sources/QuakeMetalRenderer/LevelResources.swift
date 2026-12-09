// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Metal
import QuakeAssets
import QuakeClient
import QuakeSoftwareRenderer

/// A brush model on the GPU: its triangles, face records, textures and lightmaps.
final class GPUBrush {
    let map: BSPMap
    let geometry: BrushGeometry
    let vertices: any MTLBuffer
    let indices: any MTLBuffer
    let faces: any MTLBuffer
    let textures: any MTLBuffer
    let texels: any MTLBuffer
    let lighting: any MTLBuffer

    init(map: BSPMap, device: any MTLDevice) throws(MetalRendererError) {
        self.map = map
        let geometry = BrushGeometry(map: map)
        self.geometry = geometry
        vertices = try device.makeSharedBuffer(geometry.vertices, label: "\(map.file) vertices")
        indices = try device.makeSharedBuffer(geometry.indices, label: "\(map.file) indices")
        faces = try device.makeSharedBuffer(geometry.faces, label: "\(map.file) faces")
        textures = try device.makeSharedBuffer(geometry.textures, label: "\(map.file) textures")
        texels = try device.makeSharedBuffer(geometry.texels, label: "\(map.file) texels")
        lighting = try device.makeSharedBuffer(map.lighting, label: "\(map.file) lightmaps")
    }

    /// Bytes this model holds on the GPU.
    var byteCount: Int {
        buffers.reduce(0) { $0 + $1.length }
    }

    var buffers: [any MTLBuffer] { [vertices, indices, faces, textures, texels, lighting] }
}

/// Which picture of an alias skin or sprite frame a cached texel buffer holds.
struct PictureKey: Hashable {
    let model: Int
    let group: Int
    let element: Int
}

/// Everything the renderer keeps for one level. A new level replaces the whole object, which releases
/// every buffer of the old one once the frames still drawing it complete (each holds the level until then).
final class LevelResources {
    let identity: UUID
    /// Index 0 is the world map; separate `.bsp` models follow.
    let brushes: [GPUBrush]
    /// For each model number of the level, its index in `brushes`.
    let brushForModel: [Int: Int]
    /// The level's sky, made from its last sky texture as WinQuake's R_InitSky leaves it.
    var sky = SkyLayer()
    private var pictures: [PictureKey: any MTLBuffer] = [:]
    private let device: any MTLDevice
    /// Every buffer of the level, resident while a frame draws it.
    let residency: ResidencyGroup

    init(world: ClientWorld, device: any MTLDevice) throws(MetalRendererError) {
        identity = world.identity
        self.device = device
        var brushes = [try GPUBrush(map: world.map, device: device)]
        var brushForModel: [Int: Int] = [:]
        for (number, model) in world.models.enumerated() {
            switch model {
            case .worldBrush:
                brushForModel[number] = 0
            case .brush(let map):
                brushForModel[number] = brushes.count
                brushes.append(try GPUBrush(map: map, device: device))
            case .alias, .sprite, nil:
                continue
            }
        }
        self.brushes = brushes
        self.brushForModel = brushForModel
        residency = try ResidencyGroup(device: device, label: "Level")
        for brush in brushes { residency.add(brush.buffers) }
        for brush in brushes {
            for texture in brush.geometry.surfaces.textures where texture.isSky { sky.load(texture) }
        }
    }

    var world: GPUBrush { brushes[0] }

    /// The texels of a skin or sprite frame, uploaded the first time they are drawn on this level.
    func picture(_ key: PictureKey, pixels: [UInt8]) throws(MetalRendererError) -> any MTLBuffer {
        if let cached = pictures[key] { return cached }
        let buffer = try device.makeSharedBuffer(pixels, label: "model \(key.model) picture")
        pictures[key] = buffer
        residency.add([buffer])
        return buffer
    }

    /// Bytes the level holds on the GPU.
    var byteCount: Int {
        brushes.reduce(0) { $0 + $1.byteCount } + pictures.values.reduce(0) { $0 + $1.length }
    }
}

extension MTLDevice {
    /// A shared buffer holding a copy of `values`.
    func makeSharedBuffer<Record>(_ values: [Record], label: String) throws(MetalRendererError) -> any MTLBuffer {
        let length = values.count * MemoryLayout<Record>.stride
        let buffer = values.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress, length > 0 else {
                return makeBuffer(length: 1, options: .storageModeShared)
            }
            return makeBuffer(bytes: base, length: length, options: .storageModeShared)
        }
        guard let buffer else { throw .unavailable("a \(length)-byte buffer for \(label)") }
        buffer.label = label
        return buffer
    }
}
