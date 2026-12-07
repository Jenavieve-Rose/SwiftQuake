// SPDX-License-Identifier: GPL-2.0-or-later
// Chunk handling follows id Software's WinQuake snd_mem.c (GetWavinfo).
import Foundation
import QuakeFoundation

/// A mono PCM sound from a `.wav` file, widened to 16-bit samples.
///
/// A `cue ` chunk marks where a looping sound restarts. A following `LIST`/`mark` chunk
/// gives the loop length, which shortens the sound to the end of the loop.
public struct SoundEffect: Sendable, Equatable {
    public let sampleRate: Int
    /// The bit depth stored in the file. Samples are always returned as 16-bit.
    public let storedBitsPerSample: Int
    public let samples: [Int16]
    /// The sample a looping sound jumps back to, or `nil` for a one-shot sound.
    public let loopStart: Int?

    public var duration: Double { Double(samples.count) / Double(sampleRate) }

    public init(data: Data, file: String) throws {
        var riff = BinaryReader(data, file: file, section: "RIFF")
        try riff.expectSignature("RIFF")
        let riffLength = try riff.readInt(as: UInt32.self)
        var body = try riff.subreader(at: 8, length: riffLength, section: "WAVE chunks")
        try body.expectSignature("WAVE")
        let chunks = try Chunks(reading: &body)

        guard var format = chunks.format, var audio = chunks.audio else {
            throw riff.error("missing fmt or data chunk")
        }
        let encoding = try format.read(UInt16.self)
        let channelCount = try format.read(UInt16.self)
        let sampleRate = try format.readInt(as: UInt32.self)
        try format.skip(4)
        let bytesPerSample = try format.readInt(as: UInt16.self)
        let bitsPerSample = try format.readInt(as: UInt16.self)
        try format.require(
            encoding == 1 && channelCount == 1 && sampleRate > 0 && [8, 16].contains(bitsPerSample)
                && bytesPerSample == bitsPerSample / 8,
            "expected mono 8-bit or 16-bit PCM")

        let availableCount = audio.remainingCount / bytesPerSample
        let sampleCount = chunks.loopLength.map { (chunks.loopStart ?? 0) + $0 } ?? availableCount
        try audio.require(
            audio.remainingCount.isMultiple(of: bytesPerSample)
                && sampleCount <= availableCount
                && chunks.loopStart.map { $0 < sampleCount } ?? true,
            "invalid PCM data or loop bounds")

        self.sampleRate = sampleRate
        self.storedBitsPerSample = bitsPerSample
        self.loopStart = chunks.loopStart
        self.samples = try (0..<sampleCount).map { _ in
            if bitsPerSample == 8 {
                // 8-bit WAV is unsigned with 128 as silence.
                return (Int16(try audio.readByte()) - 128) << 8
            }
            return try audio.read(Int16.self)
        }
    }

    /// The chunks of a WAVE body that Quake reads. Other chunks are skipped.
    private struct Chunks {
        var format: BinaryReader?
        var audio: BinaryReader?
        var loopStart: Int?
        var loopLength: Int?

        init(reading body: inout BinaryReader) throws {
            while !body.isAtEnd {
                let name = try body.readFixedLengthString(byteCount: 4)
                let length = try body.readInt(as: UInt32.self)
                // Several retail sounds end in a LIST/INFO chunk with a garbage length. It holds
                // only editor metadata, so it is the one chunk whose size may be ignored.
                if name == "LIST", length > body.remainingCount,
                    body.bytes.dropFirst(body.position).starts(with: "INFO".utf8)
                {
                    break
                }
                var chunk = try body.subreader(at: body.position, length: length, section: name)
                try body.skip(length)
                // Chunks are word-aligned.
                if !length.isMultiple(of: 2), !body.isAtEnd { try body.skip(1) }
                try record(name: name, chunk: &chunk)
            }
        }

        private mutating func record(name: String, chunk: inout BinaryReader) throws {
            switch name {
            case "fmt " where format == nil:
                format = chunk
            case "data" where audio == nil:
                audio = chunk
            case "cue " where loopStart == nil:
                try chunk.skip(24)
                loopStart = try chunk.readInt(as: UInt32.self)
            case "LIST" where loopStart != nil && loopLength == nil && chunk.count >= 24:
                try chunk.skip(16)
                let length = try chunk.readInt(as: UInt32.self)
                if try chunk.readFixedLengthString(byteCount: 4) == "mark" { loopLength = length }
            default:
                break
            }
        }
    }
}
