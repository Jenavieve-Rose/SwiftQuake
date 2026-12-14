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
///
/// ``GameWindowView`` makes one when the player has chosen a game folder and renderer, and ``GameView`` calls
/// ``tick(timestamp:target:isFullScreen:)`` from its display link. Each tick feeds the gamepad into the
/// ``session``, advances the game, copies the player's video and renderer variables onto the ``display`` and
/// the presentation target, draws the frame, and paints the mixer into the ``AudioOutput``. The view also
/// forwards keyboard and mouse events with ``enqueue(_:)``, and the app calls ``loseFocus()``,
/// ``regainFocus()``, ``didWake()`` and ``shutDown()`` as the window and the machine change state.
///
/// The controller doesn't resize the window itself. It sets ``windowRequest`` and ``windowUnit`` and the view
/// carries them out.
///
/// A controller plays one game from start to finish. When the console's `game` command asks for another mod,
/// the controller shuts itself down and calls ``onSwitchGame``, and the window makes a new controller for the
/// new game.
///
/// ```swift
/// let controller = try GameController(choice: choice)
/// controller.onQuit = { NSApp.terminate(nil) }
/// controller.onSwitchGame = { game in /* Make a controller for `game` in the same window. */ }
/// controller.tick(timestamp: link.timestamp, target: target, isFullScreen: false)
/// ```
@MainActor
final class GameController {
    /// The data folder, game and renderer this controller was started with.
    ///
    /// It's what the player chose at launch, except that ``LaunchChoice/game`` is different in a controller
    /// made after the `game` command switched mod.
    let choice: LaunchChoice

    /// The game being played: host, server, client and the screen's contents.
    private(set) var session: GameSession

    /// The renderers, and which one this game uses.
    let display: GameDisplay

    /// Where this game's `config.cfg`, saves and scripts live.
    private let profile: GameProfile

    /// The sound mixer, which paints into ``output``'s rings.
    private var audio: GameAudio

    /// The sound device that plays what the mixer paints.
    private let output = AudioOutput()

    /// The CD-audio stand-in that plays the level's music track.
    private let music: MusicPlayer

    /// The first connected gamepad, read once a frame.
    private let gamepad = ControllerInput()

    /// The display link timestamp of the last tick, or `nil` after a focus change or sleep.
    ///
    /// The next tick treats a `nil` as no time having passed.
    private var lastTimestamp: CFTimeInterval?

    /// Counts the frames drawn, for `scr_showfps`.
    private var frameRate = FrameRateCounter()

    /// The software video mode last applied, so a new `vid_mode` is seen once.
    private var appliedVideoMode: Int?

    /// The `vid_fullscreen` value last written from the window, so a change from the menu stands out.
    private var writtenFullScreen: String?

    /// The drawable's width and height in pixels last written to `vid_width` and `vid_height`.
    private var writtenDrawable: (Int, Int) = (0, 0)

    /// What the window should do next: set by the video menu, carried out by the view.
    var windowRequest: WindowRequest?

    /// The screen's shown size in device pixels, or `nil` when the screen follows the window's own shape.
    ///
    /// A windowed game is sized in whole multiples of it, so the picture fills the window.
    private(set) var windowUnit: (width: Int, height: Int)?

    /// Called when the player quits from the game's menu or console.
    var onQuit: () -> Void = {}

    /// Called with the new `-game` value when the console's `game` command switches mod.
    ///
    /// The value is `id1` for the base game, or the mod folders joined by `;`, oldest first, such as
    /// `quoth;mymod`. This controller has already shut down by then, so the window starts a new one.
    var onSwitchGame: (String) -> Void = { _ in }

    /// Creates a controller that loads the chosen game, starts it and opens its main menu.
    ///
    /// Each game's `config.cfg` and saves go in a folder named after the game inside `supportDirectory`, which is
    /// `~/Library/Application Support/SwiftQuake` by default. The data folder itself is only read. A game with no
    /// saved configuration starts with mouse look on. A game other
    /// than `id1` starts with `-game` and the game's name as its launch arguments. A renderer name that isn't
    /// recognised gives the software renderer.
    ///
    /// ```swift
    /// let controller = try GameController(choice: choice)
    /// ```
    ///
    /// - Parameters:
    ///   - choice: The data folder, the game and the renderer to run. The game may be several mod folders
    ///     joined by `;`.
    ///   - supportDirectory: The folder for settings and saves, or `nil` for the default one.
    /// - Throws: The error from opening the game's files, finding Application Support, loading the game's
    ///   assets, or creating the session or display. A game folder that doesn't exist gives a
    ///   `MalformedDataError`.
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

    /// A Boolean value that indicates whether a `timedemo` is playing.
    ///
    /// While one plays, the view runs frames back to back instead of once per refresh.
    var isTimedemoPlaying: Bool { session.isTimedemoPlaying }

    /// Queues a keyboard or mouse event for the game to read on its next frame.
    ///
    /// - Parameter event: The key change or pointer movement from the view.
    func enqueue(_ event: InputEvent) {
        session.enqueue(event)
    }

    // MARK: Frames

    /// Runs one display refresh: a host frame when the clock allows it, then the picture and the sound.
    ///
    /// The time since the last tick is capped at a quarter of a second, and is 0 on the first tick after
    /// ``regainFocus()`` or ``didWake()``. When the game asks to quit, the controller shuts down, calls
    /// ``onQuit`` and returns without drawing. When the `game` command asks for another mod, it shuts down and
    /// calls ``onSwitchGame`` instead, also without drawing.
    ///
    /// ```swift
    /// controller.tick(timestamp: link.timestamp, target: target, isFullScreen: isFullScreen)
    /// ```
    ///
    /// - Parameters:
    ///   - timestamp: The display link's timestamp for this refresh, in seconds.
    ///   - target: The presentation target the frame is drawn on, which also receives the screen size and
    ///     scaling the player chose.
    ///   - isFullScreen: Whether the window is full screen now, to keep `vid_fullscreen` in step.
    func tick(timestamp: CFTimeInterval, target: LayerPresentationTarget, isFullScreen: Bool) {
        let elapsed = lastTimestamp.map { max(0, min(timestamp - $0, 0.25)) } ?? 0
        lastTimestamp = timestamp
        for event in gamepad.poll() { session.enqueue(.key(event)) }
        let frame = session.advance(by: Float(elapsed))
        if session.isQuitRequested {
            quit()
            return
        }
        if let games = session.requestedGames {
            switchGame(to: games.isEmpty ? "id1" : games.joined(separator: ";"))
            return
        }
        applySettings(to: target)
        applyVideo(to: target, isFullScreen: isFullScreen)
        session.framesPerSecond = number("scr_showfps", 0) != 0 ? frameRate.countFrame(at: timestamp) : nil
        draw(on: target)
        updateSound(frameTime: frame?.duration ?? elapsed)
    }

    /// Draws the session's current frame, or just its 2D screen when there is no 3D view.
    ///
    /// A frame that fails to draw is dropped.
    ///
    /// - Parameter target: The presentation target to draw on.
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

    /// Hears the frame, paints the mixer into the sound device, and keeps the music playing.
    ///
    /// It reads `volume`, `snd_spatial` and `bgmvolume` each call. While the client isn't signed on the mixer
    /// hears nothing, and the music stops unless a local server is running.
    ///
    /// - Parameter frameTime: The length of the host frame in seconds, or the time since the last tick when
    ///   no host frame ran.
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

    /// Copies `viewsize` and the other renderer variables onto the display's settings.
    ///
    /// The others are `con_notifytime`, `crosshair` with `cl_crossx` and `cl_crossy`, and `sw_hudscale`.
    ///
    /// The display's settings are written only when something changed.
    ///
    /// - Parameter target: The presentation target. It isn't used by this function.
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

    /// Applies the video menu's settings, and keeps `vid_fullscreen` in step with the window both ways.
    ///
    /// The settings are the software renderer's mode and how it is scaled, or the Metal renderer's display
    /// options.
    ///
    /// A change to the drawable's size is copied to `vid_width` and `vid_height`. When the menu changes
    /// `vid_fullscreen` away from the window's state, ``windowRequest`` is set; otherwise the window's
    /// state is written to the variable.
    ///
    /// - Parameters:
    ///   - target: The presentation target, whose layout gives the drawable's size.
    ///   - isFullScreen: Whether the window is full screen now.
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

    /// Gives the software renderer's screen the size of the chosen video mode, as `VID_SetMode` does.
    ///
    /// The screen is shown 4:3 as on WinQuake's monitors, or in whole multiples with `vid_integerscale 1`.
    ///
    /// A mode picked in the menu also sizes the window or fills the screen; the first one, at launch, leaves
    /// the window as the launcher set it. It also sets ``windowUnit``, which is `nil` for the mode that
    /// matches the display.
    ///
    /// - Parameter target: The presentation target, which gets the screen size and scaling.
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

    /// Copies the Metal renderer's display variables (`vid_fill`, `scr_hudstyle`, `scr_hudscale`,
    /// `scr_sbaralpha` and `r_resolution`) onto the display and the presentation target.
    ///
    /// The Metal renderer's screen is always the classic 320 by 240 one, so ``windowUnit`` is that size
    /// unless the picture fills the window.
    ///
    /// - Parameter target: The presentation target, which gets the scaling and screen size.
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

    /// Returns the numeric value of a console variable.
    ///
    /// - Parameters:
    ///   - name: The variable's name, such as `viewsize`.
    ///   - fallback: The value to return when the variable isn't defined.
    /// - Returns: The variable's value read as a number, or `fallback`.
    private func number(_ name: String, _ fallback: Float) -> Float {
        session.host.interpreter.variables.value(named: name).map(QuakeNumber.value(of:)) ?? fallback
    }

    // MARK: Lifecycle

    /// Releases every held key so nothing sticks, and pauses the sound and music, when the window loses
    /// focus.
    func loseFocus() {
        session.loseFocus()
        gamepad.reset()
        output.pause()
        music.pause()
    }

    /// Resumes the sound and music when the window has focus again.
    ///
    /// The next tick counts no elapsed time.
    func regainFocus() {
        lastTimestamp = nil
        output.resume()
        music.resume(volume: number("bgmvolume", 1))
    }

    /// Restarts the clocks and the sound output after sleep, so the gap doesn't count as game time.
    func didWake() {
        lastTimestamp = nil
        session.resetWallClock()
        output.restart()
    }

    /// Writes the bindings and archived variables to this game's `config.cfg` (`Host_WriteConfiguration`).
    func saveConfiguration() {
        try? profile.saveConfiguration(
            of: session.host.interpreter, isMouseLooking: session.host.buttons.isHeld(.mouseLook))
    }

    /// Moves the settings of earlier versions into the game's named folder, the first time the game runs.
    ///
    /// SwiftQuake 1.3 and earlier kept them in a folder named from a hash of the game folder's path.
    ///
    /// - Parameters:
    ///   - profile: The profile for the game's named folder, which receives the old settings.
    ///   - choice: The launch choice, whose folder and game give the path the old folder was named from.
    private static func moveLegacySettings(of profile: GameProfile, choice: LaunchChoice) {
        guard let files = try? GameFileSystem(directory: choice.folder, game: choice.game) else { return }
        profile.moveLegacySettings(from: files.directory)
    }

    /// Writes the configuration, leaves the game and closes every socket, as `Host_Shutdown` does.
    ///
    /// A server tells its players it is going, and the client tells its server it is leaving.
    func shutDown() {
        saveConfiguration()
        session.shutDown()
    }

    /// Shuts this game down, stops the music and sound, and calls ``onSwitchGame`` with the next game.
    ///
    /// It does the first half of `COM_SwitchGame` (`vkQuake/common.c`): the configuration is written and this
    /// game ends. The window does the rest by opening the new game in a new controller.
    ///
    /// - Parameter game: The new `-game` value: `id1`, or the mod folders joined by `;`, oldest first.
    private func switchGame(to game: String) {
        shutDown()
        music.stop()
        output.pause()
        onSwitchGame(game)
    }

    /// Shuts the game down, stops the music and sound, and calls ``onQuit``.
    private func quit() {
        shutDown()
        music.stop()
        output.pause()
        onQuit()
    }
}

/// A window change the video menu asked for.
///
/// ``GameController`` sets ``GameController/windowRequest`` when the player picks a video mode or changes
/// `vid_fullscreen`. ``GameView`` carries the request out on its next frame and clears it.
///
/// ```swift
/// if let request = controller.windowRequest {
///     controller.windowRequest = nil
///     perform(request, isFullScreen: isFullScreen)
/// }
/// ```
enum WindowRequest: Equatable {
    /// Enter full screen when `true`, or leave it when `false`.
    case fullScreen(Bool)

    /// Leave full screen if needed, and size the window's content to near `width` by `height` points.
    ///
    /// When the window keeps whole multiples of the screen's size, the nearest multiple that fits is used.
    case windowed(width: Int, height: Int)
}
