// SPDX-License-Identifier: GPL-2.0-or-later
// The console's scrollback follows id Software's WinQuake console.c (Con_CheckResize, Con_Linefeed, Con_Print,
// Con_DrawNotify, Con_DrawConsole): a ring of fixed-width lines with word wrap and coloured text.
import QuakeAssets
import QuakeClient

/// The console's text as the screen shows it: lines 38 characters wide in a 16 KiB ring.
///
/// The text is a ring of fixed-width lines, as WinQuake's `con_text` is. The line width depends on the screen
/// width and the number of lines is the ring's size divided by it. ``print(_:time:)`` appends text and wraps
/// words, ``resize(toScreenWidth:)`` follows the video mode, and the drawing methods of
/// `IndexedFramebuffer` read the lines back: the full console with ``currentLine`` as its bottom, and the
/// notify lines at the top of the view, which use ``lineTimes`` to expire.
///
/// ```swift
/// var console = ConsoleText()
/// console.resize(toScreenWidth: framebuffer.canvasWidth)
/// console.print(Array("Playing demo\n".utf8), time: hud.time)
/// ```
public struct ConsoleText: Sendable {
    /// The size of the text ring in bytes, 16384 (`CON_TEXTSIZE`).
    static let capacity = 16384
    /// How many recent lines can show at the top of the view, 4 (`NUM_CON_TIMES`).
    static let notifyLineCount = 4
    /// The first bytes that mark a message to draw in the alternate (high-bit) character set: 1 and 2.
    ///
    /// The marker itself isn't stored.
    static let colouredMarkers: Set<UInt8> = [1, 2]

    /// The number of characters in a line, the screen's width in characters less two of margin
    /// (`con_linewidth`).
    public private(set) var lineWidth = (ViewProjection.screenWidth >> 3) - 2
    /// The number of lines the ring holds at the current ``lineWidth`` (`con_totallines`).
    private(set) var lineCount: Int

    /// The ring: ``lineCount`` lines of ``lineWidth`` bytes, padded with spaces (`con_text`).
    ///
    /// A byte with the high bit set is drawn in the alternate character set.
    private(set) var text: [UInt8]

    /// The line being written (`con_current`), counting up without wrapping.
    private(set) var currentLine: Int

    /// The column in the current line where the next character goes (`con_x`).
    private var column = 0

    /// A Boolean value that indicates whether the last character printed was a carriage return, so that the
    /// next one overwrites the current line instead of starting a new one (`cr`).
    private var returnsToLineStart = false

    /// When each of the last four lines was started (`con_times`); 0 for never.
    private(set) var lineTimes: [4 of Double] = .init(repeating: 0)

    /// Creates an empty console for the 320-pixel-wide screen.
    ///
    /// Every line is blank, and ``currentLine`` is the last of the ring.
    public init() {
        lineCount = Self.capacity / lineWidth
        text = Array(repeating: UInt8(ascii: " "), count: Self.capacity)
        currentLine = lineCount - 1
    }

    /// Fits the lines to a screen `screenWidth` pixels wide and forgets the notify times (`Con_CheckResize`).
    ///
    /// No line is rewrapped: each keeps its characters that still fit, and the newest lines stay last.
    ///
    /// Nothing happens when the new line width equals the old one. Otherwise the ring is rebuilt, ``lineWidth``
    /// and ``lineCount`` change, and ``currentLine`` becomes the last line.
    ///
    /// ```swift
    /// console.resize(toScreenWidth: 640)  // lineWidth is now 78
    /// ```
    ///
    /// - Parameter screenWidth: The width of the screen in pixels. The line width is this divided by 8, less
    ///   two, and at least 1.
    public mutating func resize(toScreenWidth screenWidth: Int) {
        let width = max((screenWidth >> 3) - 2, 1)
        guard width != lineWidth else { return }
        let oldWidth = lineWidth
        let oldCount = lineCount
        let old = text
        lineWidth = width
        lineCount = Self.capacity / width
        text = Array(repeating: UInt8(ascii: " "), count: Self.capacity)
        let current = currentLine
        for line in 0..<min(oldCount, lineCount) {
            let source = ((current - line + oldCount) % oldCount) * oldWidth
            let target = (lineCount - 1 - line) * width
            for column in 0..<min(oldWidth, width) { text[target + column] = old[source + column] }
        }
        lineTimes = .init(repeating: 0)
        currentLine = lineCount - 1
        column = 0
    }

    /// Appends text, wrapping words that would cross the right edge (`Con_Print`).
    ///
    /// A newline ends the line and a carriage return makes the next text replace it. A first byte of 1 or 2
    /// makes the whole message use the alternate character set. Each line that is started records `time`
    /// for the notify area.
    ///
    /// ```swift
    /// console.print(Array("first line\n".utf8), time: 1)
    /// ```
    ///
    /// - Parameters:
    ///   - message: The characters to print, as bytes.
    ///   - time: The current time in seconds (`realtime`), stored as the start time of each line begun.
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

    /// Moves to a new, blank line and stamps its start time for the notify area.
    ///
    /// This is `Con_Linefeed` and the time stamp that `Con_Print` sets. The time goes in ``lineTimes``, if
    /// the line number isn't negative.
    ///
    /// - Parameter time: The current time in seconds, stored as the line's start time.
    private mutating func startLine(time: Double) {
        column = 0
        currentLine += 1
        let start = (currentLine % lineCount) * lineWidth
        text.replaceSubrange(start..<(start + lineWidth), with: repeatElement(UInt8(ascii: " "), count: lineWidth))
        if currentLine >= 0 { lineTimes[currentLine % Self.notifyLineCount] = time }
    }

    /// Returns the characters of line `number`, counting as ``currentLine`` does.
    ///
    /// - Parameter number: The line's number; a value below 0 is read as 0. The ring holds the last
    ///   ``lineCount`` lines, so an older number reads the ring's wrapped-around line.
    /// - Returns: The line's ``lineWidth`` bytes, padded with spaces.
    func line(_ number: Int) -> ArraySlice<UInt8> {
        let start = (max(number, 0) % lineCount) * lineWidth
        return text[start..<(start + lineWidth)]
    }
}

extension IndexedFramebuffer {
    /// Draws the console's background, its text and the line being typed (`Con_DrawConsole`).
    ///
    /// The background comes first, then as many lines as fit above its bottom, `consoleBackscroll` lines
    /// back, and the input line with its cursor below them when one is given.
    ///
    /// Text is drawn a character in from the left edge, 8 pixels to a glyph and 8 rows to a line. The bottom
    /// 16 rows of the console are kept for the input line.
    ///
    /// ```swift
    /// framebuffer.drawConsole(
    ///     state.console, lines: consoleLines(hud, screenHeight: framebuffer.canvasHeight),
    ///     background: pictures.loadedPicture(at: PictureLibrary.consoleBackground), input: hud.screen,
    ///     sheet: pictures.characters)
    /// ```
    ///
    /// - Parameters:
    ///   - console: The text to draw.
    ///   - lines: The console's height in canvas pixels. Nothing is drawn when it is 0 or less.
    ///   - background: The console's picture, or `nil` to draw no background.
    ///   - input: The typed line, cursor and scroll position; `consoleBackscroll` is how many lines back the
    ///     text is scrolled, and `consoleLine` is the input line, drawn only when it is not `nil`.
    ///   - sheet: The character sheet's palette indices.
    mutating func drawConsole(
        _ console: ConsoleText, lines: Int, background: IndexedImage?, input: ScreenInput, sheet: [UInt8]
    ) {
        guard lines > 0 else { return }
        if let background { drawConsoleBackground(background, lines: lines) }
        let rows = (lines - 16) >> 3
        var y = lines - 16 - (rows << 3)
        if rows > 0 {
            for number in (console.currentLine - rows + 1)..<(console.currentLine + 1) {
                for (offset, character) in console.line(number - input.consoleBackscroll).enumerated() {
                    drawCharacter(character, x: (offset + 1) << 3, y: y, sheet: sheet)
                }
                y += 8
            }
        }
        if let line = input.consoleLine {
            drawInputLine(line, cursor: input, width: console.lineWidth, y: lines - 16, sheet: sheet)
        }
    }

    /// Draws the line being typed, with its blinking cursor (`Con_DrawInput`).
    ///
    /// The cursor blinks at `con_cursorspeed` 4. A long line scrolls to keep the cursor in view.
    ///
    /// - Parameters:
    ///   - line: The typed line, starting with its `]` prompt.
    ///   - input: Supplies the cursor position and `realTime`, which blinks the cursor.
    ///   - width: The number of characters that fit on the line, ``ConsoleText/lineWidth``.
    ///   - y: The top of the line, in canvas pixels.
    ///   - sheet: The character sheet's palette indices.
    private mutating func drawInputLine(_ line: [UInt8], cursor input: ScreenInput, width: Int, y: Int, sheet: [UInt8])
    {
        let position = min(input.consoleCursor, line.count)
        var text = Array(line.prefix(position))
        text.append(10 + UInt8(Int(input.realTime * 4) & 1))
        while text.count < width { text.append(UInt8(ascii: " ")) }
        let start = position >= width ? 1 + position - width : 0
        for (offset, character) in text[start...].prefix(width).enumerated() {
            drawCharacter(character, x: (offset + 1) << 3, y: y, sheet: sheet)
        }
    }

    /// Draws the last few lines printed within `notifyTime` seconds, at the top of the view
    /// (`Con_DrawNotify`).
    ///
    /// Up to ``ConsoleText/notifyLineCount`` lines are drawn from the top, each one 8 rows. A chat line being
    /// typed follows them, with a blinking cursor, and keeps only its last `lineWidth` characters.
    ///
    /// ```swift
    /// framebuffer.drawNotifyLines(
    ///     console, time: hud.time, notifyTime: notifyTime, input: hud.screen, lineWidth: console.lineWidth,
    ///     sheet: pictures.characters)
    /// ```
    ///
    /// - Parameters:
    ///   - console: The text to draw.
    ///   - time: The current time in seconds.
    ///   - notifyTime: How long a line stays up, in seconds.
    ///   - input: Supplies the chat line and `realTime`, which blinks its cursor.
    ///   - lineWidth: The number of characters the chat line may show.
    ///   - sheet: The character sheet's palette indices.
    mutating func drawNotifyLines(
        _ console: ConsoleText, time: Double, notifyTime: Double, input: ScreenInput, lineWidth: Int, sheet: [UInt8]
    ) {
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
        guard let chat = input.chatLine else { return }
        // The chat line follows the notify lines, its cursor blinking.
        var text = chat + [10 + UInt8(Int(input.realTime * 4) & 1)]
        if text.count > lineWidth { text = Array(text.suffix(lineWidth)) }
        for (offset, character) in text.enumerated() {
            drawCharacter(character, x: (offset + 1) << 3, y: y, sheet: sheet)
        }
    }
}
