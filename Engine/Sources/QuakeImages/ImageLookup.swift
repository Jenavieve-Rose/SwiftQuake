// SPDX-License-Identifier: GPL-2.0-or-later
// vkQuake 1.37's `Image_LoadImage` and its external texture search (`Mod_LoadTextureTask`).
import Foundation
import QuakeAssets
import QuakeFoundation

extension GameFileSystem {
    /// The extensions `Image_LoadImage` tries, best first when two are in the same folder.
    public static let imageExtensions = ["png", "tga", "jpg", "pcx", "lmp"]

    /// Returns the best image on the search path with the given name, following vkQuake's `Image_LoadImage`.
    ///
    /// `name` has no extension. The lookup tries each of ``imageExtensions``; of the files found, the one from
    /// the highest folder on the search path wins, then the earlier extension. A file that doesn't decode
    /// throws, where vkQuake warns and draws nothing.
    ///
    /// ```swift
    /// if let image = try files.image(named: "gfx/conback") { upload(image) }
    /// ```
    ///
    /// - Parameters:
    ///   - name: The path of the image under the game folders, without an extension.
    ///   - minimumPriority: The lowest search-path priority a winning file may have; 0 accepts any folder.
    /// - Returns: The decoded image, or `nil` when no file is found or the winner is in a folder below
    ///   `minimumPriority`.
    /// - Throws: The decoder's error when the winning file is malformed.
    public func image(named name: String, minimumPriority: Int = 0) throws -> DecodedImage? {
        var best: (file: GameFile, extension: String)?
        for fileExtension in Self.imageExtensions {
            guard let found = try? file("\(name).\(fileExtension)") else { continue }
            if best.map({ found.priority > $0.file.priority }) ?? true { best = (found, fileExtension) }
        }
        guard let best, best.file.priority >= minimumPriority else { return nil }
        let path = "\(name).\(best.extension)"
        switch best.extension {
        case "pcx": return try ImageDecoders.decodePCX(best.file.contents, file: path)
        case "lmp": return ImageDecoders.decodeLMP(best.file.contents)
        default: return try ImageDecoders.decodeSTB(best.file.contents, file: path)
        }
    }

    /// Returns the external image that replaces a BSP texture in a brush model, following vkQuake's
    /// `Mod_LoadTextureTask`.
    ///
    /// The lookup tries `textures/<map>/<texture>`, then `textures/<texture>`, where `<map>` is the model's
    /// path without its first five characters (`maps/`) and its extension, and a warp texture's leading `*`
    /// or `!` is written `#`. For the spawned level any folder may supply the image; for other brush models
    /// only the model's folder or a higher one may (vkQuake's `effective_min_path_id`). Sky textures aren't
    /// looked up here, because vkQuake loads them as skies.
    ///
    /// ```swift
    /// let image = try files.externalTexture(named: "city2_3", forMap: mapFile, isLevel: true)
    /// ```
    ///
    /// - Parameters:
    ///   - texture: The BSP texture's name.
    ///   - map: The brush model's file, whose path and folder priority steer the search.
    ///   - isLevel: Whether the model is the spawned level, which may take an image from any folder.
    /// - Returns: The replacement image, or `nil` when none exists or the texture is a sky.
    /// - Throws: The decoder's error when the winning file is malformed.
    public func externalTexture(named texture: String, forMap map: GameFile, isLevel: Bool) throws -> DecodedImage? {
        guard !texture.lowercased().hasPrefix("sky") else { return nil }
        let fileName = texture.hasPrefix("*") || texture.hasPrefix("!") ? "#" + texture.dropFirst() : texture
        let minimumPriority = isLevel ? 0 : map.priority
        if let image = try image(
            named: "textures/\(Self.strippingExtension(String(map.path.dropFirst(5))))/\(fileName)",
            minimumPriority: minimumPriority)
        {
            return image
        }
        return try image(named: "textures/\(fileName)", minimumPriority: minimumPriority)
    }

    /// Returns `path` without a final `.ext` that comes after the last `/`, as `COM_StripExtension` does.
    ///
    /// - Parameter path: A file path, such as `maps/start.bsp`.
    /// - Returns: The path without its extension, or `path` unchanged when it has none.
    static func strippingExtension(_ path: String) -> String {
        guard let dot = path.lastIndex(of: "."), !path[dot...].contains("/") else { return path }
        return String(path[..<dot])
    }
}
