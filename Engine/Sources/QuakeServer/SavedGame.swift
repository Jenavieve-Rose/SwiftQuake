// SPDX-License-Identifier: GPL-2.0-or-later
// The version 5 save file follows id Software's WinQuake host_cmd.c (Host_SavegameComment,
// Host_Savegame_f, Host_Loadgame_f). Numbers are written and read in the C locale whatever the
// process locale, so a save made in one language loads in any other.
import Foundation
import QuakeFoundation

/// A saved single-player game: the header lines, then the globals and every edict as text blocks.
///
/// The file is plain text in WinQuake's version 5 format, so saves made by the original engine load here
/// and the reverse. It holds, in order: the version number; the ``comment`` line; the sixteen
/// ``spawnParameters``, one per line; the ``skill``; the ``levelName``; the ``time``; the 64
/// ``lightStyles``, one per line; then ``entityText``, which is the globals block and one block for each
/// entity.
///
/// ``GameServer/savedGame(comment:)`` makes a value from a running level, and ``bytes`` is the file's
/// content. ``init(bytes:file:)`` reads a file back, and ``GameServer/restore(_:file:)`` puts a value
/// into a freshly loaded level.
///
/// ```swift
/// let comment = SavedGame.comment(levelName: Array("the Slipgate Complex".utf8), killedMonsters: 0, totalMonsters: 23)
/// let saved = try server.savedGame(comment: comment)
/// try saves.write(saved.bytes, as: "s0")
/// let loaded = try SavedGame(bytes: saved.bytes, file: "s0.sav")
/// ```
public struct SavedGame: Sendable, Equatable {
    /// The save file format's version number, written as the file's first line.
    ///
    /// ``init(bytes:file:)`` refuses a file with any other number.
    public static let version = 5

    /// The length of the ``comment`` in bytes (`SAVEGAME_COMMENT_LENGTH`).
    public static let commentLength = 39

    /// The number of spawn parameters a save holds (`NUM_SPAWN_PARMS`).
    public static let spawnParameterCount = 16

    /// The number of light styles a save holds (`MAX_LIGHTSTYLES`).
    public static let lightStyleCount = 64

    /// What a light style with no pattern is written as.
    static let defaultLightStyle = Array("m".utf8)

    /// The level name and kill count, padded with underscores, as the load menu lists it.
    ///
    /// It is ``commentLength`` bytes long when made by ``comment(levelName:killedMonsters:totalMonsters:)``.
    /// ``title`` shows it with spaces in place of the underscores.
    public var comment: [UInt8]

    /// The player's spawn parameters when the level started (`svs.clients->spawn_parms`).
    ///
    /// There are ``spawnParameterCount`` of them. QuakeC fills them in to carry the player's items and
    /// health from one level to the next.
    public var spawnParameters: [Float]

    /// The skill level the game was played at.
    public var skill: Int

    /// The level's file name without extension, such as `e1m1` (`sv.name`).
    public var levelName: String

    /// The level's clock in seconds when the game was saved (`sv.time`).
    public var time: Double

    /// The pattern of each light style, one string of letters for each of the ``lightStyleCount`` styles.
    ///
    /// A style with no pattern is stored as `m`, the normal brightness.
    public var lightStyles: [[UInt8]]

    /// The globals block followed by one block per edict.
    public var entityText: [UInt8]

    /// Creates a saved game from its parts.
    ///
    /// - Parameters:
    ///   - comment: The comment line, as ``comment(levelName:killedMonsters:totalMonsters:)`` makes it.
    ///   - spawnParameters: The player's spawn parameters, ``spawnParameterCount`` of them.
    ///   - skill: The skill level.
    ///   - levelName: The level's name, such as `e1m1`.
    ///   - time: The level's clock in seconds.
    ///   - lightStyles: The light style patterns, ``lightStyleCount`` of them.
    ///   - entityText: The globals block followed by one block per edict.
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

    /// Returns the comment line for a save: the level name, then the kill count, with underscores for
    /// spaces.
    ///
    /// The result is ``commentLength`` bytes. The level name starts at the first byte and is cut if it is
    /// longer than the line. The text `kills:%3i/%3i` (kills, then total) starts at byte 22, and
    /// everything left over is filled with spaces. Finally every space becomes an underscore, because
    /// the save file reads the comment as one word. This follows `Host_SavegameComment` (`host_cmd.c`).
    ///
    /// ```swift
    /// let comment = SavedGame.comment(levelName: Array("start".utf8), killedMonsters: 3, totalMonsters: 12)
    /// // "start_________________kills:__3/_12____"
    /// ```
    ///
    /// - Parameters:
    ///   - levelName: The level's title as bytes.
    ///   - killedMonsters: The number of monsters the player has killed.
    ///   - totalMonsters: The number of monsters in the level.
    /// - Returns: The ``commentLength`` bytes of the comment.
    public static func comment(levelName: [UInt8], killedMonsters: Int, totalMonsters: Int) -> [UInt8] {
        var text = [UInt8](repeating: UInt8(ascii: " "), count: commentLength)
        for (index, byte) in levelName.prefix(commentLength).enumerated() { text[index] = byte }
        let kills = Array(
            String(format: "kills:%3i/%3i", Int32(clamping: killedMonsters), Int32(clamping: totalMonsters)).utf8)
        for (index, byte) in kills.enumerated() where 22 + index < commentLength { text[22 + index] = byte }
        return text.map { $0 == UInt8(ascii: " ") ? UInt8(ascii: "_") : $0 }
    }

    /// The save file's content, as `Host_Savegame_f` writes it.
    ///
    /// The header is one value per line, with floats written as `%f`, followed by ``entityText``.
    /// ``init(bytes:file:)`` reads the same bytes back.
    public var bytes: [UInt8] {
        var text = Array("\(Self.version)\n".utf8) + comment + [UInt8(ascii: "\n")]
        for parameter in spawnParameters { text += Array(String(format: "%f\n", Double(parameter)).utf8) }
        text += Array("\(skill)\n\(levelName)\n".utf8)
        text += Array(String(format: "%f\n", time).utf8)
        for style in lightStyles { text += style + [UInt8(ascii: "\n")] }
        return text + entityText
    }

    /// Creates a saved game by reading a save file's content.
    ///
    /// The header is whitespace-separated words, as `Host_Loadgame_f` reads them with `fscanf`. The skill
    /// may be a float, as in Quake 1.06 saves. Everything after the last light style becomes
    /// ``entityText``.
    ///
    /// ```swift
    /// let saved = try SavedGame(bytes: Array(fileData), file: "s0.sav")
    /// ```
    ///
    /// - Parameters:
    ///   - bytes: The whole file.
    ///   - file: The file's name, used in the error.
    /// - Throws: `MalformedDataError` when the version isn't ``version``, or when the file ends before
    ///   the last light style.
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
///
/// ``SavedGame/init(bytes:file:)`` makes one over the file's bytes and reads the header from it a word at
/// a time. When the header has been read, `position` is where ``SavedGame/entityText`` begins.
///
/// ```swift
/// var words = HeaderWords(bytes: bytes, file: "s0.sav")
/// let version = words.integer()
/// let comment = try words.next("comment")
/// ```
private struct HeaderWords {
    /// The whole save file.
    let bytes: [UInt8]

    /// The file's name, used in errors.
    let file: String

    /// The index in ``bytes`` of the next word, after any whitespace that follows the last one read.
    var position = 0

    /// Reads the next word and skips the whitespace after it, as `fscanf ("%s\n")` does.
    ///
    /// A word is a run of bytes above the space character.
    ///
    /// - Parameter section: The part of the header being read, named in the error.
    /// - Returns: The word's bytes.
    /// - Throws: `MalformedDataError` when the file ends before another word.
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

    /// Reads the next word as a floating-point number in the C locale.
    ///
    /// - Parameter section: The part of the header being read, named in the error.
    /// - Returns: The number the word spells.
    /// - Throws: `MalformedDataError` when the file ends before another word.
    mutating func number(_ section: String) throws(MalformedDataError) -> Float {
        let word = String(decoding: try next(section), as: UTF8.self)
        return CLocaleNumbers.float(word)
    }

    /// Reads the next word as a whole number, for the version at the start of the file.
    ///
    /// - Returns: The number, or `nil` when the file has no more words or the word isn't a whole number.
    mutating func integer() -> Int? {
        (try? next("version")).flatMap { Int(String(decoding: $0, as: UTF8.self)) }
    }
}
