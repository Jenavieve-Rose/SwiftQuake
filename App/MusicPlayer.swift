// SPDX-License-Identifier: GPL-2.0-or-later
// Stands in for id Software's WinQuake cd_win.c (CDAudio_Play, CDAudio_Stop, CDAudio_Pause, CDAudio_Update with
// bgmvolume): CD track N is played from `music/trackNN.wav` or `.ogg` in the game folder, then id1.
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
            trackURL = Self.url(for: newTrack, in: files)
            player = trackURL.flatMap { try? AVAudioPlayer(contentsOf: $0) }
            player?.numberOfLoops = -1
            if player == nil { trackURL = nil }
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

    private static func url(for track: Int, in files: GameFileSystem) -> URL? {
        guard track >= 2 else { return nil }
        let name = String(format: "music/track%02d", track)
        return files.looseFileURL(name + ".wav") ?? files.looseFileURL(name + ".ogg")
    }
}
