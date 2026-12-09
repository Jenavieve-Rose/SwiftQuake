// SPDX-License-Identifier: GPL-2.0-or-later
// The frame follows id Software's WinQuake host.c (_Host_Frame: input, commands, server, client, then
// SCR_UpdateScreen, S_Update and CDAudio_Update) and sys_win.c's main loop, driven by the display instead of a
// busy loop. Host_Shutdown writes config.cfg as the game quits.
import AppKit
import QuakeAssets
import QuakeClient
import QuakeCommands
import QuakeFoundation
import QuakeHost
import QuakeMetalRenderer
import QuakeSoftwareRenderer

/// One running game: the session, the display, the sound device and the music, advanced once per screen refresh.
@MainActor
final class GameController {
    let choice: LaunchChoice
    private(set) var session: GameSession
    let display: GameDisplay
    private let profile: GameProfile
    private var audio: GameAudio
    private let output = AudioOutput()
    private let music: MusicPlayer
    private let gamepad = ControllerInput()
    private var lastTimestamp: CFTimeInterval?
    /// Called when the player quits from the game's menu or console.
    var onQuit: () -> Void = {}

    /// `supportDirectory` holds each game's `config.cfg` and saves; by default `~/Library/Application Support/SwiftQuake`.
    init(choice: LaunchChoice, supportDirectory: URL? = nil) throws {
        self.choice = choice
        let files = try GameFileSystem(directory: choice.folder, game: choice.game)
        let assets = try GameAssets(files: files)
        let support =
            try supportDirectory
            ?? FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            ).appending(path: "SwiftQuake", directoryHint: .isDirectory)
        profile = GameProfile(
            gameDirectory: files.directory, supportDirectory: support, gameFiles: PackedScripts(files: files))
        session = try GameSession(assets: assets)
        session.saveDirectory = SaveDirectory(profile: profile)
        display = try GameDisplay(assets: assets, backend: GameDisplay.Backend(rawValue: choice.renderer) ?? .software)
        // The software renderer keeps WinQuake's 320 by 200; the Metal renderer draws one pixel per window pixel.
        display.metal.resolution = .native
        audio = GameAudio(assets: assets)
        music = MusicPlayer(files: files)
        let launchArguments = choice.game == "id1" ? [] : ["-game", choice.game]
        session.start(scripts: profile, launchArguments: launchArguments)
        // WinQuake plays the start-up demos here; SwiftQuake opens the main menu instead.
        session.openMainMenu()
    }

    /// Where typed keys go, so the view knows whether to capture the mouse.
    var keyDestination: KeyDestination { session.keyDestination }

    func enqueue(_ event: InputEvent) {
        session.enqueue(event)
    }

    // MARK: Frames

    /// One display refresh: a host frame when the clock allows it, then the picture and the sound.
    func tick(timestamp: CFTimeInterval, target: LayerPresentationTarget) {
        let elapsed = lastTimestamp.map { min(timestamp - $0, 0.25) } ?? 0
        lastTimestamp = timestamp
        for event in gamepad.poll() { session.enqueue(.key(event)) }
        let frame = session.advance(by: Float(elapsed))
        if session.isQuitRequested {
            quit()
            return
        }
        applySettings(to: target)
        draw(on: target)
        updateSound(frameTime: frame?.duration ?? elapsed)
    }

    private func draw(on target: LayerPresentationTarget) {
        do {
            if let frame = session.displayFrame {
                try display.show(frame, on: target)
            } else {
                try display.showScreen(session.displayHUD, palette: session.screenPalette, on: target)
            }
        } catch {
            // A frame the GPU could not take is dropped; the next one tries again.
        }
    }

    private func updateSound(frameTime: Double) {
        audio.mixer.settings.volume = number("volume", 0.7)
        for sound in session.takeMenuSounds() { audio.playLocalSound(sound) }
        if let frame = session.latestRenderFrame, session.client.isSignedOn {
            _ = audio.hear(frame, frameTime: frameTime)
        } else {
            audio.hearNothing(frameTime: frameTime)
        }
        audio.paint(into: output.ring)
        let bgmVolume = number("bgmvolume", 1)
        if session.client.isSignedOn {
            music.play(track: session.client.musicTrack.track, volume: bgmVolume)
        } else if session.server == nil {
            music.stop()
        } else {
            music.setVolume(bgmVolume)
        }
    }

    /// `viewsize`, the clear colour and the other renderer variables, and how the picture fits the window.
    private func applySettings(to target: LayerPresentationTarget) {
        var settings = display.settings
        settings.viewSize = min(max(number("viewsize", 100), 30), 120)
        settings.notifyTime = Double(number("con_notifytime", 3))
        if settings != display.settings { display.settings = settings }
        target.scaling = display.backend == .software ? .integer : .aspectCorrect
    }

    private func number(_ name: String, _ fallback: Float) -> Float {
        session.host.interpreter.variables.value(named: name).map(QuakeNumber.value(of:)) ?? fallback
    }

    // MARK: Lifecycle

    /// The window lost focus: every held key is released so nothing sticks, and the sound pauses.
    func loseFocus() {
        session.loseFocus()
        gamepad.reset()
        output.pause()
        music.pause()
    }

    func regainFocus() {
        lastTimestamp = nil
        output.resume()
        music.resume(volume: number("bgmvolume", 1))
    }

    /// After sleep the gap is not game time.
    func didWake() {
        lastTimestamp = nil
        session.resetWallClock()
        output.restart()
    }

    /// Host_WriteConfiguration: bindings and archived variables go to this game's `config.cfg`.
    func saveConfiguration() {
        try? profile.saveConfiguration(of: session.host.interpreter)
    }

    /// `Host_Shutdown`: the configuration is written, a server tells its players it is going, the
    /// client tells its server it is leaving, and every socket closes.
    func shutDown() {
        saveConfiguration()
        session.shutDown()
    }

    private func quit() {
        shutDown()
        music.stop()
        output.pause()
        onQuit()
    }
}
