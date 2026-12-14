// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Metal
import QuakeAssets
import QuakeClient
import QuakeSoftwareRenderer

/// A brush model on the GPU: its triangles, face records, textures and lightmaps.
///
/// ``BrushGeometry`` turns the model's BSP data into arrays of the records in `ShaderTypes.swift`, and this
/// class copies each array into a shared Metal buffer once, when the level loads. The world and every
/// separate `.bsp` model (doors, platforms) are one `GPUBrush` each. The buffers never change afterwards;
/// what changes from frame to frame is written to the frame's upload arena instead.
///
/// ```swift
/// let brush = try GPUBrush(map: world.map, device: device)
/// residency.add(brush.buffers)
/// ```
final class GPUBrush {
    /// The model's BSP data.
    let map: BSPMap

    /// The triangles, face records and texels built from ``map``, before they were copied to the GPU.
    let geometry: BrushGeometry

    /// The model's ``WorldVertex`` values.
    let vertices: any MTLBuffer

    /// The 32-bit triangle indices into ``vertices``.
    let indices: any MTLBuffer

    /// The ``FaceRecord`` of each face.
    let faces: any MTLBuffer

    /// The ``TextureRecord`` of each texture.
    let textures: any MTLBuffer

    /// The texture pixels that the ``TextureRecord`` values point into.
    let texels: any MTLBuffer

    /// The level's lightmap bytes, as `BSPMap` has them.
    let lighting: any MTLBuffer

    /// Creates the model's buffers from its BSP data.
    ///
    /// - Parameters:
    ///   - map: The BSP data of the world or of a separate brush model.
    ///   - device: The device that owns the buffers.
    /// - Throws: `MetalRendererError.unavailable` when a buffer can't be allocated.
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

    /// The number of bytes this model holds on the GPU.
    ///
    /// - Complexity: O(*n*), where *n* is the number of buffers (six).
    var byteCount: Int {
        buffers.reduce(0) { $0 + $1.length }
    }

    /// The model's six buffers, for adding to a residency group.
    var buffers: [any MTLBuffer] { [vertices, indices, faces, textures, texels, lighting] }
}

/// Which picture of an alias skin or sprite frame a cached texel buffer holds.
///
/// A skin or sprite frame may be a single picture or a group of pictures that animate, so a picture is named
/// by its model, the group and the element in the group. ``LevelResources/picture(_:pixels:)`` uses the key
/// to upload each picture once.
///
/// ```swift
/// let texels = try level.picture(PictureKey(model: pose.model, group: skinNumber, element: element), pixels: pixels)
/// ```
struct PictureKey: Hashable {
    /// The model number of the alias model or sprite.
    let model: Int

    /// The skin number or sprite frame that holds the picture.
    let group: Int

    /// The picture's index within the group.
    let element: Int
}

/// Everything the renderer keeps for one level.
///
/// A new level replaces the whole object, which releases every buffer of the old one once the frames still
/// drawing it complete (each holds the level until then).
///
/// The level has one ``GPUBrush`` for the world and one for each separate brush model, the sky made from the
/// level's sky texture, and the texels of alias skins and sprite frames, which are uploaded the first time
/// they are drawn. Every buffer is added to ``residency``, so a frame names that one set to keep the level
/// resident.
///
/// ```swift
/// let level = try LevelResources(world: world, device: device)
/// let brush = level.brushForModel[modelNumber].map { level.brushes[$0] }
/// ```
final class LevelResources {
    /// The identity of the client world these resources were made from, to tell when the level has changed.
    let identity: UUID

    /// Index 0 is the world map; separate `.bsp` models follow.
    let brushes: [GPUBrush]
    /// For each model number of the level, its index in `brushes`.
    let brushForModel: [Int: Int]
    /// The level's sky, made from its last sky texture as WinQuake's R_InitSky leaves it.
    var sky = SkyLayer()

    /// The texels of each skin or sprite picture that has been drawn on this level.
    private var pictures: [PictureKey: any MTLBuffer] = [:]

    /// The device that owns the buffers.
    private let device: any MTLDevice

    /// Every buffer of the level, resident while a frame draws it.
    let residency: ResidencyGroup

    /// Creates the buffers for every brush model of a level and the level's sky.
    ///
    /// - Parameters:
    ///   - world: The loaded level, with its world map and models.
    ///   - device: The device that owns the buffers.
    /// - Throws: `MetalRendererError.unavailable` when a buffer or the residency set can't be made.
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

    /// The world model, which is always the first brush.
    var world: GPUBrush { brushes[0] }

    /// Returns the buffer holding the texels of a skin or sprite frame, uploading them the first time.
    ///
    /// A new buffer is added to ``residency``.
    ///
    /// - Parameters:
    ///   - key: Which picture is wanted.
    ///   - pixels: The picture's palette indices, used only when the picture isn't cached yet.
    /// - Returns: The shared buffer of the picture's texels.
    /// - Throws: `MetalRendererError.unavailable` when the buffer can't be allocated.
    func picture(_ key: PictureKey, pixels: [UInt8]) throws(MetalRendererError) -> any MTLBuffer {
        if let cached = pictures[key] { return cached }
        let buffer = try device.makeSharedBuffer(pixels, label: "model \(key.model) picture")
        pictures[key] = buffer
        residency.add([buffer])
        return buffer
    }

    /// The number of bytes the level holds on the GPU, counting every brush and every cached picture.
    ///
    /// - Complexity: O(*n*), where *n* is the number of brushes plus the number of cached pictures.
    var byteCount: Int {
        brushes.reduce(0) { $0 + $1.byteCount } + pictures.values.reduce(0) { $0 + $1.length }
    }
}

extension MTLDevice {
    /// Returns a shared buffer holding a copy of `values`.
    ///
    /// An empty array gives a one-byte buffer, because Metal can't make an empty one.
    ///
    /// ```swift
    /// let vertices = try device.makeSharedBuffer(geometry.vertices, label: "start.bsp vertices")
    /// ```
    ///
    /// - Parameters:
    ///   - values: The records to copy, laid out at their `MemoryLayout` stride.
    ///   - label: The name the buffer shows in GPU captures; it also appears in the error message.
    /// - Returns: The new buffer.
    /// - Throws: `MetalRendererError.unavailable` when the buffer can't be allocated.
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
