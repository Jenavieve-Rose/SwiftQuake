// SPDX-License-Identifier: GPL-2.0-or-later
// Model bounds follow id Software's WinQuake model.c (Mod_LoadAliasModel, Mod_LoadSpriteModel,
// Mod_LoadBrushModel), which `setmodel` copies into `mins` and `maxs`.
import Foundation
import QuakeAssets
import QuakeFoundation

/// A type that loads what precaching needs from the game data: each model's bounds and collision geometry.
///
/// ``LevelBuiltins`` asks its provider for a model's bounds when a QuakeC spawn function precaches
/// the model, so that a later `setmodel` can size the entity. ``GameAssets`` is the provider the game
/// uses; tests pass a stub that returns fixed bounds.
///
/// ```swift
/// let spawner = LevelSpawner(program: program, resources: assets)
/// ```
public protocol LevelResourceProvider: Sendable {
    /// Returns the bounds WinQuake's model loader gives the model at `path`.
    ///
    /// Throws when the model is missing or malformed, which in WinQuake ends the level (`Mod_ForName`
    /// with `crash` set).
    ///
    /// - Parameter path: The model's path in the game data, such as `progs/player.mdl`.
    /// - Returns: The model's bounds, relative to its origin.
    /// - Throws: An error from the file system or the model's parser when the model can't be loaded.
    func modelBounds(at path: String) throws -> BSPBounds

    /// Returns the brush model at `path`, or `nil` when the file holds another kind of model.
    ///
    /// The server collides with a solid entity through its brush model's hulls, and that model can be a file of
    /// its own, such as `maps/b_explob.bsp`. The default implementation returns `nil`.
    ///
    /// - Parameters:
    ///   - path: The model's path in the game data.
    ///   - profile: The profile the level runs under, which decides whether a BSP2 file is accepted.
    /// - Returns: The brush model, or `nil` for an alias model or a sprite.
    /// - Throws: An error from the file system or the model's parser when the model can't be loaded.
    func brushModel(at path: String, profile: EngineProfile) throws -> BSPMap?
}

extension LevelResourceProvider {
    /// Returns `nil`, for a provider that has no brush models.
    ///
    /// - Parameters:
    ///   - path: The model's path in the game data. It is ignored.
    ///   - profile: The level's profile. It is ignored.
    /// - Returns: Always `nil`.
    public func brushModel(at path: String, profile: EngineProfile) throws -> BSPMap? { nil }
}

extension GameAssets: LevelResourceProvider {
    /// Returns the bounds of an alias model, sprite or brush model.
    ///
    /// Alias models span ±16 units whatever their shape; sprites span their largest frame;
    /// brush models span their world submodel, grown by one unit.
    ///
    /// - Parameter path: The model's path in the game data. The file's first four bytes decide its kind.
    /// - Returns: The model's bounds, relative to its origin.
    /// - Throws: An error when the file is missing or isn't a valid model of its kind.
    public func modelBounds(at path: String) throws -> BSPBounds {
        let file = try files.file(path)
        switch file.contents.prefix(4) {
        case Data("IDPO".utf8):
            _ = try AliasModel(data: file.contents, file: path)
            return BSPBounds(minimum: SIMD3(repeating: -16), maximum: SIMD3(repeating: 16))
        case Data("IDSP".utf8):
            let sprite = try SpriteModel(data: file.contents, file: path)
            // C divides the integer sizes before converting, truncating toward zero.
            let width = Float(sprite.maximumWidth / 2)
            let height = Float(sprite.maximumHeight / 2)
            return BSPBounds(minimum: SIMD3(-width, -width, -height), maximum: SIMD3(width, width, height))
        default:
            return try BSPMap(data: file.contents, file: file.path, source: file.source).world.cullingBounds
        }
    }

    /// Returns the brush model at `path`, or `nil` when the file is an alias model or a sprite.
    ///
    /// - Parameters:
    ///   - path: The model's path in the game data. The file's first four bytes decide its kind.
    ///   - profile: The profile to decode a brush model under.
    /// - Returns: The brush model, or `nil` for another kind of model.
    /// - Throws: An error when the file is missing or isn't a valid brush model.
    public func brushModel(at path: String, profile: EngineProfile) throws -> BSPMap? {
        let file = try files.file(path)
        guard ![Data("IDPO".utf8), Data("IDSP".utf8)].contains(file.contents.prefix(4)) else { return nil }
        return try BSPMap(data: file.contents, file: file.path, source: file.source, profile: profile)
    }
}
