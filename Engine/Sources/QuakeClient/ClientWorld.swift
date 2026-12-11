// SPDX-License-Identifier: GPL-2.0-or-later
// Precache loading follows id Software's WinQuake cl_parse.c (CL_ParseServerInfo).
import Foundation
import QuakeAssets
import QuakeFoundation

/// A model the server precached, decoded and ready to draw.
public enum ClientModel: Sendable {
    /// Model 0 of the world map, or one of its inline brush models (`*1`, `*2`…).
    case worldBrush(submodel: Int)
    /// A separate `.bsp` file used as a model, such as an ammo box.
    case brush(BSPMap)
    case alias(AliasModel)
    case sprite(SpriteModel)

    var trailEffects: AliasModel.Effects {
        if case .alias(let model) = self { return model.effects }
        return []
    }

    var hasRandomSync: Bool {
        switch self {
        case .alias(let model): model.syncType == .random
        case .sprite(let model): model.syncType == .random
        case .worldBrush, .brush: false
        }
    }
}

/// The level the server described in `svc_serverinfo`: its map and every precached model and sound.
public struct ClientWorld: Sendable {
    /// Which level this client has loaded: 1 for its first, counting up.
    public let generation: Int
    /// Unique to this load of the level, across every client: a renderer that sees a new identity starts the
    /// level afresh, even when another client loaded the same map with the same generation.
    public let identity = UUID()
    public let levelName: String
    public let map: BSPMap
    /// The profile the level was loaded under; renderers size their pools from its limits.
    public let profile: EngineProfile
    /// Indexed like `modelNames`; slot 0 is `nil`.
    public let models: [ClientModel?]
    public let modelNames: [String]
    /// Indexed like `soundNames`; `nil` for slot 0 and for sounds that failed to load.
    public let sounds: [SoundEffect?]
    public let soundNames: [String]
    /// Sounds that could not be loaded. WinQuake prints them and plays on without them.
    public let missingSounds: [String]

    /// Loads every precache. A missing or broken model stops the client, as it does in WinQuake.
    init(info: ServerInfo, assets: GameAssets, generation: Int, profile: EngineProfile? = nil) throws {
        guard info.modelNames.count > 1, info.modelNames[1].hasSuffix(".bsp") else {
            throw ProtocolViolation("model 1 must be the world map")
        }
        let (map, levelProfile) = try Self.loadLevel(info.modelNames[1], from: assets, profile: profile)
        var models: [ClientModel?] = [nil, .worldBrush(submodel: 0)]
        for path in info.modelNames.dropFirst(2) {
            models.append(try Self.loadModel(path, world: map, from: assets, profile: levelProfile))
        }
        var sounds: [SoundEffect?] = [nil]
        var missing: [String] = []
        for name in info.soundNames.dropFirst() {
            let sound = try? assets.sound(at: "sound/" + name)
            if sound == nil { missing.append(name) }
            sounds.append(sound)
        }
        self.generation = generation
        levelName = info.levelName
        self.map = map
        self.profile = levelProfile
        self.models = models
        modelNames = info.modelNames
        self.sounds = sounds
        soundNames = info.soundNames
        missingSounds = missing
    }

    /// The level's map under `profile`; without one, classic, or extended when only the extended rules read it.
    private static func loadLevel(
        _ path: String, from assets: GameAssets, profile: EngineProfile?
    ) throws -> (BSPMap, EngineProfile) {
        if let profile { return (try loadMap(path, from: assets, profile: profile, isLevel: true), profile) }
        do {
            return (try loadMap(path, from: assets, profile: .classic, isLevel: true), .classic)
        } catch {
            guard let map = try? loadMap(path, from: assets, profile: .extended, isLevel: true) else { throw error }
            return (map, .extended)
        }
    }

    private static func loadMap(
        _ path: String, from assets: GameAssets, profile: EngineProfile, isLevel: Bool
    ) throws -> BSPMap {
        let file = try assets.files.file(path)
        guard profile == .extended else { return try BSPMap(data: file.contents, file: path, source: file.source) }
        return try BSPMap(
            data: file.contents, file: path, source: file.source, profile: profile,
            sidecars: assets.files.sidecars(forMap: file, isLevel: isLevel))
    }

    private static func loadModel(
        _ path: String, world: BSPMap, from assets: GameAssets, profile: EngineProfile
    ) throws -> ClientModel {
        if path.hasPrefix("*") {
            guard let submodel = Int(path.dropFirst()), world.submodels.indices.contains(submodel) else {
                throw ProtocolViolation("no inline model \(path) in \(world.file)")
            }
            return .worldBrush(submodel: submodel)
        }
        if path.hasSuffix(".mdl") { return .alias(try assets.aliasModel(at: path)) }
        if path.hasSuffix(".spr") { return .sprite(try assets.spriteModel(at: path)) }
        if path.hasSuffix(".bsp") { return .brush(try loadMap(path, from: assets, profile: profile, isLevel: false)) }
        throw ProtocolViolation("unknown model type: \(path)")
    }

    /// The precache index of a model path, for temporary entities that name their model.
    func modelIndex(of path: String) -> Int? {
        modelNames.firstIndex(of: path)
    }
}
