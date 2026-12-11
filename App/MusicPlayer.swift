// SPDX-License-Identifier: GPL-2.0-or-later
// Stands in for id Software's WinQuake cd_win.c (CDAudio_Play, CDAudio_Stop, CDAudio_Pause, CDAudio_Update with
// bgmvolume): CD track N is played from `music/trackNN` in any format Core Audio reads (WAV, Ogg, MP3, FLAC, AAC…),
// in the game folder, then id1.
import AVFoundation
import QuakeAssets

/// The level's music. A missing or unreadable track is silence, never an error.
@MainActor
final class MusicPlayer {
    private let files: GameFileSystem
    private var player: AVAudioPlayer?
    private var track = 0
    /// The file being played, or `nil` for silence.
    private(set) var trackURL: URL?

    init(files: GameFileSystem) {
        self.files = files
    }

    /// `svc_cdtrack` asks for a track; the client loops it, as `CDAudio_Play (cl.cdtrack, true)` does. Track 1 was
    /// the CD's data track, so it and 0 mean no music.
    func play(track newTrack: Int, volume: Float) {
        if newTrack != track {
            track = newTrack
            player?.stop()
            (trackURL, player) = Self.open(track: newTrack, in: files)
            player?.numberOfLoops = -1
        }
        setVolume(volume)
    }

    /// `bgmvolume`: 0 to 1. At 0 the track is paused, as `CDAudio_Update` pauses the CD.
    func setVolume(_ volume: Float) {
        guard let player else { return }
        let volume = min(max(volume, 0), 1)
        player.volume = volume
        if volume == 0, player.isPlaying { player.pause() }
        if volume > 0, !player.isPlaying { player.play() }
    }

    func pause() { player?.pause() }

    func resume(volume: Float) {
        if volume > 0 { player?.play() }
    }

    func stop() {
        player?.stop()
        player = nil
        trackURL = nil
        track = 0
    }

    /// The extensions tried for a track, in order: WinQuake ports' WAV and Ogg first, then every other type Core Audio
    /// reads. A file macOS cannot decode is skipped for the next one.
    static let extensions = [
        "wav", "ogg", "oga", "opus", "flac", "mp3", "m4a", "aac", "adts", "aiff", "aif", "aifc", "caf", "mp2", "mp1",
        "mpa", "mpeg", "m1a", "m2a", "m4b", "m4r", "mp4", "mpg4", "mov", "qt", "3gp", "3gpp", "3g2", "3gp2", "w64",
        "sd2", "au", "snd", "ac3", "ec3", "eac3", "amr", "awb", "loas", "latm", "xhe",
    ]

    /// The first of the track's files that opens: the game's folder before id1, then in `extensions` order.
    private static func open(track: Int, in files: GameFileSystem) -> (URL?, AVAudioPlayer?) {
        guard track >= 2 else { return (nil, nil) }
        let name = String(format: "music/track%02d", track)
        for url in files.looseFileURLs(anyOf: extensions.map { name + "." + $0 }) {
            if let player = try? AVAudioPlayer(contentsOf: url) { return (url, player) }
        }
        return (nil, nil)
    }
}
