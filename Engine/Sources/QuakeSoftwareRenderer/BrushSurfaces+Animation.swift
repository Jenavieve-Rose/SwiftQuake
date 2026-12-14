// SPDX-License-Identifier: GPL-2.0-or-later
// Texture animation follows id Software's WinQuake model.c (Mod_LoadTextures) and r_surf.c
// (R_TextureAnimation).
import QuakeFoundation

extension BrushSurfaces {
    /// Frames of one animation, by the digit or letter after the `+`.
    private static let animationSlots = 10

    /// Links `+0name`…`+9name` into one cycle and `+aname`…`+jname` into its alternate, as the loader does.
    ///
    /// Starting from each texture whose name begins with `+` and that isn't linked yet, the method gathers the
    /// textures whose names match after the first two characters. A digit after the `+` places a texture in
    /// the main cycle, and a letter from `a` to `j` (either case) places it in the alternate cycle. Each cycle
    /// is as long as its highest slot, and the textures in it get their ``BrushTexture/animationTotal``,
    /// ``BrushTexture/animationMinimum``, ``BrushTexture/animationMaximum`` and
    /// ``BrushTexture/animationNext``. The first texture of each cycle becomes the other cycle's
    /// ``BrushTexture/alternateAnimation``, when both exist. A slot with no texture in it is skipped.
    ///
    /// ```swift
    /// var textures = map.textures.map { texture -> BrushTexture? in
    ///     texture.map {
    ///         BrushTexture(name: $0.name, width: $0.width, height: $0.height, mipLevels: $0.mipLevels.elements)
    ///     }
    /// }
    /// BrushSurfaces.linkAnimations(&textures)
    /// ```
    ///
    /// - Parameter textures: The level's textures in file order, with `nil` for a missing one. The method
    ///   changes only their animation fields.
    static func linkAnimations(_ textures: inout [BrushTexture?]) {
        for index in textures.indices {
            guard let texture = textures[index], texture.name.first == "+", texture.animationNext == nil else {
                continue
            }
            var frames = [Int?](repeating: nil, count: animationSlots)
            var alternates = [Int?](repeating: nil, count: animationSlots)
            var frameCount = 0
            var alternateCount = 0
            for candidate in index..<textures.count {
                guard let other = textures[candidate], other.name.first == "+",
                    candidate == index || other.name.dropFirst(2) == texture.name.dropFirst(2)
                else { continue }
                switch slot(of: other.name) {
                case .frame(let number):
                    frames[number] = candidate
                    frameCount = max(frameCount, number + 1)
                case .alternate(let number):
                    alternates[number] = candidate
                    alternateCount = max(alternateCount, number + 1)
                case nil:
                    continue
                }
            }
            link(frames.prefix(frameCount), alternateFirst: alternateCount > 0 ? alternates[0] : nil, in: &textures)
            link(
                alternates.prefix(alternateCount), alternateFirst: frameCount > 0 ? frames[0] : nil, in: &textures)
        }
    }

    /// Where a texture sits in its animation, as its name says.
    ///
    /// ``slot(of:)`` reads it from the character after the `+`, and ``linkAnimations(_:)`` uses the number to
    /// place the texture in a cycle.
    private enum Slot {
        /// A frame of the main cycle, numbered from 0, named with a digit after the `+`.
        case frame(Int)

        /// A frame of the alternate cycle, numbered from 0, named with a letter from `a` to `j` after the `+`.
        case alternate(Int)
    }

    /// Returns the place in an animation that the character after the `+` of a texture's name gives.
    ///
    /// The character `0` to `9` is a frame of the main cycle, and `a` to `j` or `A` to `J` is a frame of the
    /// alternate cycle.
    ///
    /// - Parameter name: The texture's name, beginning with `+`.
    /// - Returns: The slot, or `nil` when the character isn't a digit or a letter in that range.
    private static func slot(of name: String) -> Slot? {
        guard let character = name.unicodeScalars.dropFirst().first else { return nil }
        let upper = character.properties.uppercaseMapping.unicodeScalars.first ?? character
        if let digit = Int(String(character)), (0..<animationSlots).contains(digit) { return .frame(digit) }
        let offset = Int(upper.value) - Int(UnicodeScalar("A").value)
        return (0..<animationSlots).contains(offset) ? .alternate(offset) : nil
    }

    /// Fills in the animation fields of the textures in one cycle.
    ///
    /// Each texture gets a time window of ``BrushTexture/animationStep`` tenths of a second at its position,
    /// the whole cycle's length, and the next texture in the cycle (the last one points back to the first).
    /// A missing frame inside the cycle is a load error in WinQuake; here the slot is skipped and its
    /// predecessor's `animationNext` is `nil`.
    ///
    /// - Parameters:
    ///   - cycle: The texture indices of the cycle in order, with `nil` for an empty slot.
    ///   - alternateFirst: The index of the other cycle's first texture, stored as each texture's
    ///     ``BrushTexture/alternateAnimation``, or `nil` to leave that field alone.
    ///   - textures: The level's textures, indexed by the values in `cycle`.
    private static func link(_ cycle: ArraySlice<Int?>, alternateFirst: Int?, in textures: inout [BrushTexture?]) {
        let count = cycle.count
        for (position, slot) in cycle.enumerated() {
            guard let index = slot else { continue }
            textures[index]?.animationTotal = count * BrushTexture.animationStep
            textures[index]?.animationMinimum = position * BrushTexture.animationStep
            textures[index]?.animationMaximum = (position + 1) * BrushTexture.animationStep
            textures[index]?.animationNext = cycle[cycle.startIndex + (position + 1) % count]
            if let alternateFirst { textures[index]?.alternateAnimation = alternateFirst }
        }
    }

    /// Returns the frame of a texture's cycle to show at `time`, as `R_TextureAnimation` does.
    ///
    /// The method switches to the alternate cycle first, if the entity's frame is not zero and the texture
    /// has one. A texture that isn't animated is returned as it is. Otherwise the time in tenths of a second,
    /// modulo the cycle's length, picks the frame whose window contains it. WinQuake stops with an error on a
    /// broken or endless cycle; this method returns the texture it had reached.
    ///
    /// ```swift
    /// let index = brush.tables.animatedTexture(surface.textureIndex, time: time, entityFrame: entityFrame)
    /// ```
    ///
    /// - Parameters:
    ///   - base: The index in ``textures`` of the texture the face names.
    ///   - time: The client's time, in seconds.
    ///   - entityFrame: The frame of the entity that owns the face. Zero selects the main cycle; any other
    ///     value selects the alternate cycle.
    /// - Returns: The index in ``textures`` of the texture to draw.
    package func animatedTexture(_ base: Int, time: Double, entityFrame: Int) -> Int {
        var current = base
        if entityFrame != 0, let alternate = textures[current].alternateAnimation { current = alternate }
        let total = textures[current].animationTotal
        guard total != 0 else { return current }
        let relative = Int(Int32(saturating: time * 10)) % total
        var steps = 0
        while textures[current].animationMinimum > relative || textures[current].animationMaximum <= relative {
            guard let next = textures[current].animationNext, steps <= 100 else { return current }
            current = next
            steps += 1
        }
        return current
    }
}
