// SPDX-License-Identifier: GPL-2.0-or-later
// Precache loading follows id Software's WinQuake cl_parse.c (CL_ParseServerInfo).
import Foundation
import QuakeAssets
import QuakeFoundation

/// A model the server precached, decoded and ready to draw.
///
/// ``ClientWorld/models`` holds one for each model name in the server's precache list, in the same order.
/// The case follows from the name: `*n` names an inline brush model of the world map, and a file name's
/// extension (`.bsp`, `.mdl`, `.spr`) picks the other three.
///
/// ```swift
/// if case .alias(let model) = world.models[entity.model] ?? nil { draw(model) }
/// ```
public enum ClientModel: Sendable {
    /// Model 0 of the world map, or one of its inline brush models (`*1`, `*2`…).
    case worldBrush(submodel: Int)

    /// A separate `.bsp` file used as a model, such as an ammo box.
    case brush(BSPMap)

    /// An alias (`.mdl`) model, such as a monster or a weapon.
    case alias(AliasModel)

    /// A sprite (`.spr`) model, such as an explosion.
    case sprite(SpriteModel)

    /// The effect flags that leave a trail behind a moving alias model, or none for any other kind.
    var trailEffects: AliasModel.Effects {
        if case .alias(let model) = self { return model.effects }
        return []
    }

    /// A Boolean value that indicates whether the model starts its animation at a random frame.
    ///
    /// Only alias and sprite models have a synchronisation type; a brush model is never random.
    var hasRandomSync: Bool {
        switch self {
        case .alias(let model): model.syncType == .random
        case .sprite(let model): model.syncType == .random
        case .worldBrush, .brush: false
        }
    }
}

/// The level the server described in `svc_serverinfo`: its map and every precached model and sound.
///
/// The client makes one when it parses the server info, loading every precache from the game files before
/// play starts, as WinQuake's `CL_ParseServerInfo` does. The model and sound arrays are indexed by the
/// numbers the server uses in later messages, so slot 0 is always empty and slot 1 of ``models`` is the
/// world map. Its members hold the map, the profile it was loaded under, the decoded precaches, and the names
/// they came from.
///
/// ```swift
/// let world = try ClientWorld(info: info, assets: assets, generation: levelCount, profile: levelProfile)
/// let map = world.map
/// let model = world.models[index]
/// ```
public struct ClientWorld: Sendable {
    /// Which level this client has loaded: 1 for its first, counting up.
    public let generation: Int

    /// An identifier unique to this load of the level, across every client.
    ///
    /// A renderer that sees a new identity starts the level afresh, even when another client loaded the same
    /// map with the same ``generation``.
    public let identity = UUID()

    /// The level's name as the server sent it, the title shown on the loading screen and the scoreboard.
    public let levelName: String

    /// The world map: model 1 of the server's precache list.
    public let map: BSPMap

    /// The profile the level was loaded under.
    ///
    /// This is the profile the client was given or, when it was given none, the one the map could be read
    /// with. Separate `.bsp` models are loaded under it too, and renderers size their pools from its limits.
    public let profile: EngineProfile

    /// The decoded models, indexed like ``modelNames``; slot 0 is `nil`.
    public let models: [ClientModel?]

    /// The server's model precache list: paths, with `*n` for the world's inline models; slot 0 is empty.
    public let modelNames: [String]

    /// The decoded sounds, indexed like ``soundNames``; `nil` for slot 0 and for sounds that failed to load.
    public let sounds: [SoundEffect?]

    /// The server's sound precache list, as names relative to the `sound` directory; slot 0 is empty.
    public let soundNames: [String]

    /// The names of the sounds that couldn't be loaded, as they appear in ``soundNames``.
    ///
    /// WinQuake prints them and plays on without them.
    public let missingSounds: [String]

    /// Creates the world the server described, loading every precache.
    ///
    /// A missing or broken model stops the client, as it does in WinQuake. A sound that can't be loaded
    /// doesn't: its slot stays `nil` and its name goes in ``missingSounds``.
    ///
    /// - Parameters:
    ///   - info: The server's `svc_serverinfo`: the level name and the model and sound precache lists.
    ///   - assets: The game files to load the map, models and sounds from.
    ///   - generation: The value for ``generation``: 1 for the client's first level.
    ///   - profile: The profile the local server chose for the level, or `nil` when it isn't known, as for a
    ///     server over the network. With `nil` the map loads as classic, or as extended when only the extended
    ///     rules read it.
    /// - Throws: ``ProtocolViolation`` when model 1 isn't a `.bsp` map, an inline model number isn't in the
    ///   map, or a model's extension is unknown; the asset loaders' errors when a map or model fails to load.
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

    /// Loads the level's map and settles which profile it runs under.
    ///
    /// Given a profile, the map must load under it. Without one, the classic rules are tried first, and the
    /// extended rules only when the classic ones can't read the map.
    ///
    /// - Parameters:
    ///   - path: The map's path in the game files.
    ///   - assets: The game files to read it from.
    ///   - profile: The profile to load the map under, or `nil` to find one that reads it.
    /// - Returns: The decoded map, and the profile it was loaded under.
    /// - Throws: The loader's error when the map is missing or isn't valid. When `profile` is `nil` and
    ///   neither profile reads the map, this is the classic rules' error.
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

    /// Loads the `.bsp` file at `path` under a profile's rules.
    ///
    /// The extended profile also reads the sidecars beside the file, as vkQuake does: a `.lit` and an `.ent`
    /// for any map, and external visibility and texture WADs for the level only. The classic profile reads
    /// none.
    ///
    /// - Parameters:
    ///   - path: The map's path in the game files.
    ///   - assets: The game files to read it and its sidecars from.
    ///   - profile: The rules to decode and check the map under.
    ///   - isLevel: Whether the map is the level itself, as opposed to a model such as an ammo box.
    /// - Returns: The decoded map.
    /// - Throws: An error when the file is missing or isn't a valid map under `profile`.
    private static func loadMap(
        _ path: String, from assets: GameAssets, profile: EngineProfile, isLevel: Bool
    ) throws -> BSPMap {
        let file = try assets.files.file(path)
        guard profile == .extended else { return try BSPMap(data: file.contents, file: path, source: file.source) }
        return try BSPMap(
            data: file.contents, file: path, source: file.source, profile: profile,
            sidecars: assets.files.sidecars(forMap: file, isLevel: isLevel))
    }

    /// Loads one precached model by its path.
    ///
    /// - Parameters:
    ///   - path: The precache name: `*n` for an inline model, or a `.mdl`, `.spr` or `.bsp` path.
    ///   - world: The world map, which an inline model's number must be a submodel of.
    ///   - assets: The game files to read the model from.
    ///   - profile: The level's profile, which a `.bsp` model is loaded under. The other kinds don't use it.
    /// - Returns: The decoded model.
    /// - Throws: ``ProtocolViolation`` for a missing inline model or an unknown extension; an error when
    ///   the file is missing or invalid.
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

    /// Returns the precache index of the model named `path`, for temporary entities that name their model.
    ///
    /// - Parameter path: The model's name as it appears in ``modelNames``.
    /// - Returns: The index of the first match, or `nil` when the server didn't precache the model.
    func modelIndex(of path: String) -> Int? {
        modelNames.firstIndex(of: path)
    }
}
