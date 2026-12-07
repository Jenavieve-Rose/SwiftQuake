// SPDX-License-Identifier: GPL-2.0-or-later
// Model bounds follow id Software's WinQuake model.c (Mod_LoadAliasModel, Mod_LoadSpriteModel,
// Mod_LoadBrushModel), which `setmodel` copies into `mins` and `maxs`.
import Foundation
import QuakeAssets

/// Loads what precaching needs from the game data: each model's bounds.
public protocol LevelResourceProvider: Sendable {
    /// The bounds WinQuake's model loader gives the model at `path`. Throws when it is missing
    /// or malformed, which in WinQuake ends the level (`Mod_ForName` with `crash` set).
    func modelBounds(at path: String) throws -> BSPBounds
}

extension GameAssets: LevelResourceProvider {
    /// Alias models span ±16 units whatever their shape; sprites span their largest frame;
    /// brush models span their world submodel, grown by one unit.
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
}
