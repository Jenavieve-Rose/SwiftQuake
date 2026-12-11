// SPDX-License-Identifier: GPL-2.0-or-later
// vkQuake 1.37's `Image_LoadImage` and its external texture search (`Mod_LoadTextureTask`).
import Foundation
import QuakeAssets
import QuakeFoundation

extension GameFileSystem {
    /// The extensions `Image_LoadImage` tries, best first when two are in the same folder.
    public static let imageExtensions = ["png", "tga", "jpg", "pcx", "lmp"]

    /// `Image_LoadImage`: `name` has no extension. Of the files found, the one from the highest folder on the search
    /// path wins, then the earlier extension. `nil` when none is found or the winner is in a folder below
    /// `minimumPriority`; a file that does not decode throws, where vkQuake warns and draws nothing.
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

    /// The external image that replaces the BSP texture `texture` in the brush model `map`:
    /// `textures/<map>/<texture>`, then `textures/<texture>`, where `<map>` is the model's path without its first
    /// five characters (`maps/`) and its extension, and a warp texture's leading `*` or `!` is written `#`. For the
    /// spawned level any folder may supply it; for other brush models only the model's folder or a higher one
    /// (vkQuake's `effective_min_path_id`). Sky textures are not looked up here: vkQuake loads them as skies.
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

    /// `COM_StripExtension`: drops a final `.ext` that comes after the last `/`.
    static func strippingExtension(_ path: String) -> String {
        guard let dot = path.lastIndex(of: "."), !path[dot...].contains("/") else { return path }
        return String(path[..<dot])
    }
}
