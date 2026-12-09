// SPDX-License-Identifier: GPL-2.0-or-later
// The version 5 save file follows id Software's WinQuake host_cmd.c (Host_SavegameComment,
// Host_Savegame_f, Host_Loadgame_f). Numbers are written and read in the C locale whatever the
// process locale, so a save made in one language loads in any other.
import Foundation
import QuakeFoundation

/// A saved single-player game: the header lines, then the globals and every edict as text blocks.
public struct SavedGame: Sendable, Equatable {
    public static let version = 5
    /// `SAVEGAME_COMMENT_LENGTH`.
    public static let commentLength = 39
    /// `NUM_SPAWN_PARMS` and `MAX_LIGHTSTYLES`.
    public static let spawnParameterCount = 16
    public static let lightStyleCount = 64
    /// What a light style with no pattern is written as.
    static let defaultLightStyle = Array("m".utf8)

    /// The level name and kill count, padded with underscores, as the load menu lists it.
    public var comment: [UInt8]
    /// The player's spawn parameters when the level started (`svs.clients->spawn_parms`).
    public var spawnParameters: [Float]
    public var skill: Int
    /// `sv.name`, such as `e1m1`.
    public var levelName: String
    /// `sv.time`.
    public var time: Double
    public var lightStyles: [[UInt8]]
    /// The globals block followed by one block per edict.
    public var entityText: [UInt8]

    public init(
        comment: [UInt8], spawnParameters: [Float], skill: Int, levelName: String, time: Double,
        lightStyles: [[UInt8]], entityText: [UInt8]
    ) {
        self.comment = comment
        self.spawnParameters = spawnParameters
        self.skill = skill
        self.levelName = levelName
        self.time = time
        self.lightStyles = lightStyles
        self.entityText = entityText
    }

    /// The comment for the load and save menus, underscores shown as spaces.
    public var title: String {
        NetworkMessage.text(from: comment.map { $0 == UInt8(ascii: "_") ? UInt8(ascii: " ") : $0 })
    }

    /// Host_SavegameComment: the level name, then `kills:%3i/%3i` from column 22, spaces as underscores.
    public static func comment(levelName: [UInt8], killedMonsters: Int, totalMonsters: Int) -> [UInt8] {
        var text = [UInt8](repeating: UInt8(ascii: " "), count: commentLength)
        for (index, byte) in levelName.prefix(commentLength).enumerated() { text[index] = byte }
        let kills = Array(
            String(format: "kills:%3i/%3i", Int32(clamping: killedMonsters), Int32(clamping: totalMonsters)).utf8)
        for (index, byte) in kills.enumerated() where 22 + index < commentLength { text[22 + index] = byte }
        return text.map { $0 == UInt8(ascii: " ") ? UInt8(ascii: "_") : $0 }
    }

    /// Host_Savegame_f's file.
    public var bytes: [UInt8] {
        var text = Array("\(Self.version)\n".utf8) + comment + [UInt8(ascii: "\n")]
        for parameter in spawnParameters { text += Array(String(format: "%f\n", Double(parameter)).utf8) }
        text += Array("\(skill)\n\(levelName)\n".utf8)
        text += Array(String(format: "%f\n", time).utf8)
        for style in lightStyles { text += style + [UInt8(ascii: "\n")] }
        return text + entityText
    }

    /// Host_Loadgame_f's reading: the header is whitespace-separated words, as `fscanf` reads them.
    public init(bytes: [UInt8], file: String) throws(MalformedDataError) {
        var words = HeaderWords(bytes: bytes, file: file)
        guard let version = words.integer(), version == Self.version else {
            throw MalformedDataError(
                file: file, section: "version", offset: 0, reason: "Savegame is not version \(Self.version)")
        }
        comment = try words.next("comment")
        spawnParameters = try (0..<Self.spawnParameterCount).map { _ throws(MalformedDataError) in
            try words.number("spawn parameter")
        }
        // A float, so the float skill values of 1.06 saves load.
        skill = Int((try words.number("skill") + 0.1).rounded(.towardZero))
        levelName = String(decoding: try words.next("map name"), as: UTF8.self)
        time = Double(try words.number("time"))
        lightStyles = try (0..<Self.lightStyleCount).map { _ throws(MalformedDataError) in
            try words.next("light styles")
        }
        entityText = Array(bytes[words.position...])
    }
}

/// The words of a save's header and where the text after them starts.
private struct HeaderWords {
    let bytes: [UInt8]
    let file: String
    var position = 0

    mutating func next(_ section: String) throws(MalformedDataError) -> [UInt8] {
        while position < bytes.count, bytes[position] <= UInt8(ascii: " ") { position += 1 }
        let start = position
        while position < bytes.count, bytes[position] > UInt8(ascii: " ") { position += 1 }
        guard position > start else {
            throw MalformedDataError(file: file, section: section, offset: start, reason: "unexpected end of file")
        }
        let word = Array(bytes[start..<position])
        // `fscanf ("%s\n")` also eats the whitespace that follows.
        while position < bytes.count, bytes[position] <= UInt8(ascii: " ") { position += 1 }
        return word
    }

    mutating func number(_ section: String) throws(MalformedDataError) -> Float {
        let word = String(decoding: try next(section), as: UTF8.self)
        return CLocaleNumbers.float(word)
    }

    mutating func integer() -> Int? {
        (try? next("version")).flatMap { Int(String(decoding: $0, as: UTF8.self)) }
    }
}
