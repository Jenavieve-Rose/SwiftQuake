// SPDX-License-Identifier: GPL-2.0-or-later
// Stands in for id Software's WinQuake cd_win.c (CDAudio_Play, CDAudio_Stop, CDAudio_Pause, CDAudio_Update with
// bgmvolume): CD track N is played from `music/trackNN` in any format Core Audio reads (WAV, Ogg, MP3, FLAC, AAC…),
// in the game folder, then id1.
import AVFoundation
import QuakeAssets

/// The level's music.
///
/// A missing or unreadable track is silence, never an error.
///
/// Quake's music was CD audio tracks. This type stands in for the CD drive: a track number from the server is
/// looked up as a file named `music/trackNN` (NN being the number to two digits) in the game's folder and then
/// `id1`, and played in a loop with `AVAudioPlayer`. ``GameController`` owns one, starts a track from the
/// client's `cdtrack`, sets its volume from the `bgmvolume` variable, and pauses and resumes it with window
/// focus.
///
/// ```swift
/// let music = MusicPlayer(files: files)
/// music.play(track: 4, volume: 1)  // plays music/track04.* if a file is found
/// music.pause()
/// music.resume(volume: 1)
/// music.stop()
/// ```
@MainActor
final class MusicPlayer {
    /// The game's files, searched for loose music files.
    private let files: GameFileSystem

    /// The player of the current track, or `nil` when nothing is playing or no file could be opened.
    private var player: AVAudioPlayer?

    /// The track number last asked for, or 0 for none; a repeated request for it doesn't restart the music.
    private var track = 0

    /// The file being played, or `nil` for silence.
    private(set) var trackURL: URL?

    /// Creates a player that looks for tracks in `files`.
    ///
    /// - Parameter files: The game's file system, which supplies the loose `music` files.
    init(files: GameFileSystem) {
        self.files = files
    }

    /// Starts a track, looping, and applies the volume.
    ///
    /// `svc_cdtrack` asks for a track; the client loops it, as `CDAudio_Play (cl.cdtrack, true)` does. Track 1 was
    /// the CD's data track, so it and 0 mean no music. Asking for the track already selected keeps it playing
    /// where it is and only updates the volume. A track with no readable file leaves silence.
    ///
    /// - Parameters:
    ///   - newTrack: The CD track number from the server. Values below 2 mean no music.
    ///   - volume: The `bgmvolume` value, 0 to 1, as ``setVolume(_:)`` takes it.
    func play(track newTrack: Int, volume: Float) {
        if newTrack != track {
            track = newTrack
            player?.stop()
            (trackURL, player) = Self.open(track: newTrack, in: files)
            player?.numberOfLoops = -1
        }
        setVolume(volume)
    }

    /// Sets the music volume and starts or pauses the track to match.
    ///
    /// `bgmvolume`: 0 to 1. At 0 the track is paused, as `CDAudio_Update` pauses the CD, and it plays again
    /// when the volume rises above 0. Does nothing when no track is loaded.
    ///
    /// - Parameter volume: The `bgmvolume` value. Values outside 0 to 1 are clamped.
    func setVolume(_ volume: Float) {
        guard let player else { return }
        let volume = min(max(volume, 0), 1)
        player.volume = volume
        if volume == 0, player.isPlaying { player.pause() }
        if volume > 0, !player.isPlaying { player.play() }
    }

    /// Pauses the track, keeping its place, as when the window loses focus.
    func pause() { player?.pause() }

    /// Continues a paused track, unless the volume is 0.
    ///
    /// - Parameter volume: The current `bgmvolume` value. At 0 the track stays paused.
    func resume(volume: Float) {
        if volume > 0 { player?.play() }
    }

    /// Stops the music and forgets the track, so the next ``play(track:volume:)`` starts from the beginning.
    func stop() {
        player?.stop()
        player = nil
        trackURL = nil
        track = 0
    }

    /// The extensions tried for a track, in order: WinQuake ports' WAV and Ogg first, then every other type
    /// Core Audio reads.
    ///
    /// A file macOS cannot decode is skipped for the next one.
    static let extensions = [
        "wav", "ogg", "oga", "opus", "flac", "mp3", "m4a", "aac", "adts", "aiff", "aif", "aifc", "caf", "mp2", "mp1",
        "mpa", "mpeg", "m1a", "m2a", "m4b", "m4r", "mp4", "mpg4", "mov", "qt", "3gp", "3gpp", "3g2", "3gp2", "w64",
        "sd2", "au", "snd", "ac3", "ec3", "eac3", "amr", "awb", "loas", "latm", "xhe",
    ]

    /// Returns the player for the first of the track's files that opens: the game's folder before id1, then in
    /// `extensions` order.
    ///
    /// - Parameters:
    ///   - track: The CD track number. Below 2 finds nothing.
    ///   - files: The game's file system to search.
    /// - Returns: The file's URL and a player for it, or `nil` for both when no file can be opened.
    private static func open(track: Int, in files: GameFileSystem) -> (URL?, AVAudioPlayer?) {
        guard track >= 2 else { return (nil, nil) }
        let name = String(format: "music/track%02d", track)
        for url in files.looseFileURLs(anyOf: extensions.map { name + "." + $0 }) {
            if let player = try? AVAudioPlayer(contentsOf: url) { return (url, player) }
        }
        return (nil, nil)
    }
}
