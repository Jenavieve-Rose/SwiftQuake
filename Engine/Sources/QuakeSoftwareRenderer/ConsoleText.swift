// SPDX-License-Identifier: GPL-2.0-or-later
// The console's scrollback follows id Software's WinQuake console.c (Con_CheckResize, Con_Linefeed, Con_Print,
// Con_DrawNotify, Con_DrawConsole): a ring of fixed-width lines with word wrap and coloured text.
import QuakeAssets

/// The console's text as the screen shows it: lines 38 characters wide in a 16 KiB ring.
public struct ConsoleText: Sendable {
    /// `CON_TEXTSIZE`.
    static let capacity = 16384
    /// `NUM_CON_TIMES`: how many recent lines can show at the top of the view.
    static let notifyLineCount = 4
    /// Text starting with byte 1 or 2 is drawn in the alternate (high-bit) character set.
    static let colouredMarkers: Set<UInt8> = [1, 2]

    /// `con_linewidth`: two characters of margin on a 320-pixel screen.
    public let lineWidth = (ViewProjection.screenWidth >> 3) - 2
    let lineCount: Int
    private(set) var text: [UInt8]
    /// The line being written (`con_current`), counting up without wrapping.
    private(set) var currentLine: Int
    private var column = 0
    private var returnsToLineStart = false
    /// When each of the last four lines was started (`con_times`); 0 for never.
    private(set) var lineTimes: [4 of Double] = .init(repeating: 0)

    public init() {
        lineCount = Self.capacity / lineWidth
        text = Array(repeating: UInt8(ascii: " "), count: Self.capacity)
        currentLine = lineCount - 1
    }

    /// Con_Print: appends text, wrapping words that would cross the right edge.
    public mutating func print(_ message: some Collection<UInt8>, time: Double) {
        var characters = message[...]
        var mask: UInt8 = 0
        if let first = characters.first, Self.colouredMarkers.contains(first) {
            mask = 128
            characters = characters.dropFirst()
        }
        while let character = characters.first {
            let wordLength =
                characters.prefix(lineWidth).firstIndex { $0 <= 32 || $0 >= 128 }
                .map { characters.distance(from: characters.startIndex, to: $0) } ?? min(characters.count, lineWidth)
            let isWholeLine = wordLength == lineWidth
            if !isWholeLine && column + wordLength > lineWidth { column = 0 }
            characters = characters.dropFirst()
            if returnsToLineStart {
                currentLine -= 1
                returnsToLineStart = false
            }
            if column == 0 { startLine(time: time) }
            switch character {
            case UInt8(ascii: "\n"):
                column = 0
            case UInt8(ascii: "\r"):
                column = 0
                returnsToLineStart = true
            default:
                text[(currentLine % lineCount) * lineWidth + column] = character | mask
                column += 1
                if column >= lineWidth { column = 0 }
            }
        }
    }

    // Con_Linefeed, and the time stamp Con_Print sets for the notify area.
    private mutating func startLine(time: Double) {
        column = 0
        currentLine += 1
        let start = (currentLine % lineCount) * lineWidth
        text.replaceSubrange(start..<(start + lineWidth), with: repeatElement(UInt8(ascii: " "), count: lineWidth))
        if currentLine >= 0 { lineTimes[currentLine % Self.notifyLineCount] = time }
    }

    /// The characters of line `number`, counting as `currentLine` does.
    func line(_ number: Int) -> ArraySlice<UInt8> {
        let start = (max(number, 0) % lineCount) * lineWidth
        return text[start..<(start + lineWidth)]
    }
}

extension IndexedFramebuffer {
    /// Con_DrawConsole without the input line: the background, then as many lines as fit above its bottom.
    mutating func drawConsole(_ console: ConsoleText, lines: Int, background: IndexedImage?, sheet: [UInt8]) {
        guard lines > 0 else { return }
        if let background { drawConsoleBackground(background, lines: lines) }
        let rows = (lines - 16) >> 3
        var y = lines - 16 - (rows << 3)
        guard rows > 0 else { return }
        for number in (console.currentLine - rows + 1)..<(console.currentLine + 1) {
            for (offset, character) in console.line(number).enumerated() {
                drawCharacter(character, x: (offset + 1) << 3, y: y, sheet: sheet)
            }
            y += 8
        }
    }

    /// Con_DrawNotify: the last few lines printed within `notifyTime` seconds, at the top of the view.
    mutating func drawNotifyLines(_ console: ConsoleText, time: Double, notifyTime: Double, sheet: [UInt8]) {
        var y = 0
        for number in (console.currentLine - ConsoleText.notifyLineCount + 1)..<(console.currentLine + 1) {
            guard number >= 0 else { continue }
            let started = console.lineTimes[number % ConsoleText.notifyLineCount]
            guard started != 0, Float(time - started) <= Float(notifyTime) else { continue }
            for (offset, character) in console.line(number).enumerated() {
                drawCharacter(character, x: (offset + 1) << 3, y: y, sheet: sheet)
            }
            y += 8
        }
    }
}
