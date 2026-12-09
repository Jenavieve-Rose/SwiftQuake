// SPDX-License-Identifier: GPL-2.0-or-later
// Texture animation follows id Software's WinQuake model.c (Mod_LoadTextures) and r_surf.c
// (R_TextureAnimation).
import QuakeFoundation

extension BrushSurfaces {
    /// Frames of one animation, by the digit or letter after the `+`.
    private static let animationSlots = 10

    /// Links `+0name`…`+9name` into one cycle and `+aname`…`+jname` into its alternate, as the loader does.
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

    private enum Slot {
        case frame(Int)
        case alternate(Int)
    }

    // The character after `+`: 0-9 is a frame, a-j or A-J an alternate frame.
    private static func slot(of name: String) -> Slot? {
        guard let character = name.unicodeScalars.dropFirst().first else { return nil }
        let upper = character.properties.uppercaseMapping.unicodeScalars.first ?? character
        if let digit = Int(String(character)), (0..<animationSlots).contains(digit) { return .frame(digit) }
        let offset = Int(upper.value) - Int(UnicodeScalar("A").value)
        return (0..<animationSlots).contains(offset) ? .alternate(offset) : nil
    }

    // A missing frame inside the cycle is a load error in WinQuake; here it simply ends the chain early.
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

    /// R_TextureAnimation: the frame of a texture's cycle to show at `time`, using the alternate cycle when
    /// the entity's frame is not zero.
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
