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
    /// Counts the frames drawn, for `scr_showfps`.
    private var frameRate = FrameRateCounter()
    /// The software video mode last applied, so a new `vid_mode` is seen once.
    private var appliedVideoMode: Int?
    /// The `vid_fullscreen` value last written from the window, so a change from the menu stands out.
    private var writtenFullScreen: String?
    private var writtenDrawable: (Int, Int) = (0, 0)
    /// What the window should do next: set by the video menu, carried out by the view.
    var windowRequest: WindowRequest?
    /// The screen's shown size in device pixels: a windowed game is sized in whole multiples of it, so the
    /// picture fills the window. Nil when the screen follows the window's own shape.
    private(set) var windowUnit: (width: Int, height: Int)?
    /// Called when the player quits from the game's menu or console.
    var onQuit: () -> Void = {}

    /// `supportDirectory` holds each game's `config.cfg` and saves, in a folder named after the game; by default
    /// `~/Library/Application Support/SwiftQuake`, which also holds the copied game folders.
    init(choice: LaunchChoice, supportDirectory: URL? = nil) throws {
        self.choice = choice
        let files = try GameFileSystem(directory: choice.folder, game: choice.game)
        let assets = try GameAssets(files: files)
        let support = supportDirectory ?? GameDataLibrary.defaultLibraryFolder
        profile = GameProfile(
            gameDirectory: files.directory, supportDirectory: support, gameFiles: PackedScripts(files: files))
        Self.moveLegacySettings(of: profile, choice: choice)
        session = try GameSession(assets: assets)
        session.saveDirectory = SaveDirectory(profile: profile)
        display = try GameDisplay(assets: assets, backend: GameDisplay.Backend(rawValue: choice.renderer) ?? .software)
        // The software renderer draws the chosen video mode; the Metal renderer's resolution is `r_resolution`.
        display.metal.resolution = .native
        session.videoMenu = display.backend == .software ? .software : .metal
        audio = GameAudio(assets: assets)
        music = MusicPlayer(files: files)
        let launchArguments = choice.game == "id1" ? [] : ["-game", choice.game]
        session.start(scripts: profile, launchArguments: launchArguments)
        // SwiftQuake starts a game with mouse look on; config.cfg keeps the player's choice after that. The newline
        // first ends quake.rc's last line, which may have none.
        if !profile.hasSavedConfiguration { session.enqueue("\n+mlook\n") }
        // WinQuake plays the start-up demos here; SwiftQuake opens the main menu instead.
        session.openMainMenu()
    }

    /// Where typed keys go, so the view knows whether to capture the mouse.
    var keyDestination: KeyDestination { session.keyDestination }

    /// While a `timedemo` plays, the view runs frames back to back instead of once per refresh.
    var isTimedemoPlaying: Bool { session.isTimedemoPlaying }

    func enqueue(_ event: InputEvent) {
        session.enqueue(event)
    }

    // MARK: Frames

    /// One display refresh: a host frame when the clock allows it, then the picture and the sound.
    func tick(timestamp: CFTimeInterval, target: LayerPresentationTarget, isFullScreen: Bool) {
        let elapsed = lastTimestamp.map { max(0, min(timestamp - $0, 0.25)) } ?? 0
        lastTimestamp = timestamp
        for event in gamepad.poll() { session.enqueue(.key(event)) }
        let frame = session.advance(by: Float(elapsed))
        if session.isQuitRequested {
            quit()
            return
        }
        applySettings(to: target)
        applyVideo(to: target, isFullScreen: isFullScreen)
        session.framesPerSecond = number("scr_showfps", 0) != 0 ? frameRate.countFrame(at: timestamp) : nil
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
        let isSpatial = number("snd_spatial", 0) != 0
        output.setSpatial(isSpatial)
        audio.mixer.setSpatialVoices(isSpatial ? AudioOutput.spatialVoiceCount : 0)
        audio.paint(into: output.ring, voices: isSpatial ? output.voiceRings : [])
        if isSpatial { output.place(audio.mixer.voiceDirections) }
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
        settings.crosshair =
            number("crosshair", 1) != 0
            ? CrosshairPlacement(x: number("cl_crossx", 0), y: number("cl_crossy", 0)) : nil
        settings.hudScale = max(0, Int(number("sw_hudscale", 1)))
        if settings != display.settings { display.settings = settings }
    }

    /// The video menu's settings: the software renderer's mode and how it is scaled, or the Metal renderer's
    /// display options; and `vid_fullscreen` kept in step with the window both ways.
    private func applyVideo(to target: LayerPresentationTarget, isFullScreen: Bool) {
        let layout = target.layout
        if (layout.drawableWidth, layout.drawableHeight) != writtenDrawable {
            writtenDrawable = (layout.drawableWidth, layout.drawableHeight)
            session.setVariable(named: "vid_width", to: String(layout.drawableWidth))
            session.setVariable(named: "vid_height", to: String(layout.drawableHeight))
        }
        let windowState = isFullScreen ? "1" : "0"
        let asked = session.host.interpreter.variables.value(named: "vid_fullscreen") ?? "0"
        if let written = writtenFullScreen, QuakeNumber.value(of: asked) != QuakeNumber.value(of: written) {
            windowRequest = .fullScreen(QuakeNumber.value(of: asked) != 0)
            writtenFullScreen = asked
        } else if writtenFullScreen != windowState {
            writtenFullScreen = windowState
            session.setVariable(named: "vid_fullscreen", to: windowState)
        }
        switch display.backend {
        case .software: applySoftwareMode(to: target)
        case .metal: applyMetalDisplay(to: target)
        }
    }

    // VID_SetMode: the screen takes the mode's size, shown 4:3 as on WinQuake's monitors (or in whole
    // multiples with `vid_integerscale 1`). A mode picked in the menu also sizes the window or fills the screen;
    // the first one, at launch, leaves the window as the launcher set it.
    private func applySoftwareMode(to target: LayerPresentationTarget) {
        let mode = VideoMode.current(
            modeVariable: number("vid_mode", -1),
            defaultVariable: number(
                "_vid_default_mode_win", Float(VideoMode.defaultMode)))
        target.scaling = number("vid_integerscale", 0) != 0 ? .integer : .aspectCorrect
        let video = VideoMode.all[mode]
        defer {
            let screen = display.software.screen
            windowUnit =
                video.matchesDisplay
                ? nil
                : target.scaling == .integer
                    ? (screen.width, screen.height)
                    : (screen.width, Int((Double(screen.width) / screen.displayAspect).rounded()))
        }
        if video.matchesDisplay {
            // The display-matched mode follows the drawable, so it settles once full screen is reached.
            let layout = target.layout
            let size = VideoMode.displayMatchedSize(
                displayWidth: layout.drawableWidth, displayHeight: layout.drawableHeight,
                largestHeight: ScreenGeometry.maximumHeight)
            let screen = ScreenGeometry(width: size.width, height: size.height)
            if display.software.screen != screen {
                display.software.screen = screen
                target.screen = screen
            }
        }
        guard mode != appliedVideoMode else { return }
        let isFirst = appliedVideoMode == nil
        appliedVideoMode = mode
        if !video.matchesDisplay {
            let screen = ScreenGeometry(width: video.width, height: video.height)
            display.software.screen = screen
            target.screen = screen
        }
        guard !isFirst else { return }
        if video.isFullScreen {
            windowRequest = .fullScreen(true)
        } else {
            // WinQuake stretched its 320-wide windowed mode by two.
            let stretch = video.width <= 320 ? 2 : 1
            windowRequest = .windowed(width: video.width * stretch, height: video.height * stretch)
        }
    }

    private func applyMetalDisplay(to target: LayerPresentationTarget) {
        var options = DisplayOptions()
        options.fillsWindow = number("vid_fill", 0) != 0
        options.hudStyle = HUDStyle(rawValue: Int(number("scr_hudstyle", 0))) ?? .classic
        options.hudScale = max(0, Int(number("scr_hudscale", 0)))
        options.statusBarAlpha = number("scr_sbaralpha", 0.75)
        if options != display.metal.display { display.metal.display = options }
        let rows = Int(number("r_resolution", 0))
        let resolution: RenderResolution =
            rows == MetalResolutionChoice.classic ? .classic : rows <= 0 ? .native : .lines(rows)
        if resolution != display.metal.resolution { display.metal.resolution = resolution }
        target.scaling = options.fillsWindow ? .fill : .aspectCorrect
        target.screen = .classic
        windowUnit = options.fillsWindow ? nil : (320, 240)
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
        try? profile.saveConfiguration(
            of: session.host.interpreter, isMouseLooking: session.host.buttons.isHeld(.mouseLook))
    }

    /// SwiftQuake 1.3 kept settings in a folder named from a hash of the game folder's path; they move into the
    /// game's named folder the first time it runs.
    private static func moveLegacySettings(of profile: GameProfile, choice: LaunchChoice) {
        let original = choice.originalFolder ?? choice.folder
        guard let originalFiles = try? GameFileSystem(directory: original, game: choice.game) else { return }
        profile.moveLegacySettings(from: originalFiles.directory)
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

/// A window change the video menu asked for.
enum WindowRequest: Equatable {
    case fullScreen(Bool)
    case windowed(width: Int, height: Int)
}
