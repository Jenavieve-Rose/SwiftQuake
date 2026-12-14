// SPDX-License-Identifier: GPL-2.0-or-later
// Window life follows id Software's WinQuake vid_win.c (AppActivate on focus changes) and sys_win.c (quitting
// ends the process).
import AppKit
import QuakeMetalRenderer
import QuakeSoftwareRenderer
import SwiftUI

/// The game window's content: the game view, or why the game could not start.
///
/// ``SwiftQuakeApp`` opens one of these in a `WindowGroup` for each ``LaunchChoice`` the launcher hands over.
/// The view shows a `GameViewRepresentable`, which creates the game's `GameView` and `GameController`. If the
/// controller can't be created (the game's data is missing, say), the view shows the error text in place of
/// the game.
///
/// ```swift
/// WindowGroup("Quake", id: "game", for: LaunchChoice.self) { $choice in
///     if let choice { GameWindowView(choice: choice) }
/// }
/// ```
struct GameWindowView: View {
    /// What the launcher chose: the game folder, the game, the renderer and whether to start full screen.
    let choice: LaunchChoice

    /// The text of the error that stopped the game starting, or `nil` while the game runs.
    ///
    /// The representable sets it from `makeNSView(context:)` when ``GameController`` can't be created.
    @State private var failure: String?

    var body: some View {
        if let failure {
            ContentUnavailableView(
                "The game could not start", systemImage: "exclamationmark.triangle", description: Text(failure)
            )
            .frame(minWidth: 480, minHeight: 300)
        } else {
            GameViewRepresentable(choice: choice, failure: $failure)
                .frame(minWidth: 320, minHeight: 200)
                .navigationTitle(GameDataLibrary.title(of: choice.game))
        }
    }
}

/// Hosts the game's AppKit view in SwiftUI and ties the game's life to the view's.
///
/// `makeNSView(context:)` creates the `GameView` and its ``GameController``, and hands both to the
/// ``GameWindowCoordinator``. `dismantleNSView(_:coordinator:)` stops the view and detaches the coordinator
/// when SwiftUI removes the view, which is when the window closes.
private struct GameViewRepresentable: NSViewRepresentable {
    /// What the launcher chose, passed on to ``GameController``.
    let choice: LaunchChoice

    /// The error text shown in place of the game when it can't start; set here, read by ``GameWindowView``.
    @Binding var failure: String?

    /// Creates the coordinator that watches the window for this game.
    ///
    /// - Returns: A new coordinator, which SwiftUI keeps for the life of the view.
    func makeCoordinator() -> GameWindowCoordinator { GameWindowCoordinator() }

    /// Creates the game's view and controller, or records why it couldn't.
    ///
    /// The controller's `onQuit` ends the process, as WinQuake's `Sys_Quit` does. If creating the controller
    /// throws, the view is returned empty and the error's text is stored in `failure` on the main actor.
    ///
    /// - Parameter context: The SwiftUI context; its coordinator receives the view and controller.
    /// - Returns: The 960 by 600 point game view.
    func makeNSView(context: Context) -> GameView {
        let view = GameView(frame: NSRect(x: 0, y: 0, width: 960, height: 600))
        do {
            let controller = try GameController(choice: choice)
            controller.onQuit = { NSApp.terminate(nil) }
            view.controller = controller
            context.coordinator.attach(view: view, controller: controller, choice: choice)
        } catch {
            let message = String(describing: error)
            Task { @MainActor in failure = message }
        }
        return view
    }

    /// Does nothing, because the game view doesn't depend on any state SwiftUI changes.
    ///
    /// - Parameters:
    ///   - view: The game view.
    ///   - context: The SwiftUI context.
    func updateNSView(_ view: GameView, context: Context) {}

    /// Stops the game view and detaches the coordinator when SwiftUI removes the view.
    ///
    /// - Parameters:
    ///   - view: The game view to stop.
    ///   - coordinator: The coordinator whose observers are removed and whose configuration is saved.
    static func dismantleNSView(_ view: GameView, coordinator: GameWindowCoordinator) {
        view.stop()
        coordinator.detach()
    }
}

/// Watches the window and the Mac: focus, sleep and wake, closing and quitting.
///
/// SwiftUI makes one for each game window. ``attach(view:controller:choice:)`` registers the notification
/// observers and places the window; ``detach()`` removes the observers and saves the game's configuration.
/// The observers pass focus changes, sleep and wake, window closing and application termination on to the
/// ``GameController``, as WinQuake's `AppActivate` (`vid_win.c`) does for focus changes.
///
/// ```swift
/// let coordinator = GameWindowCoordinator()
/// coordinator.attach(view: view, controller: controller, choice: choice)
/// // …later, when the window goes away:
/// coordinator.detach()
/// ```
@MainActor
final class GameWindowCoordinator {
    /// The game's view, held weakly so the coordinator never keeps a closed window alive.
    private weak var view: GameView?

    /// The running game, or `nil` before ``attach(view:controller:choice:)`` and after ``detach()``.
    private var controller: GameController?

    /// Each notification centre with the observer token registered on it, so ``detach()`` can remove them.
    private var observers: [(NotificationCenter, any NSObjectProtocol)] = []

    /// A Boolean value that indicates whether ``placeWindow(fullScreen:)`` has already run, so the window is
    /// only sized and centred once.
    private var hasPlacedWindow = false

    /// Starts watching the window and the Mac for this game, and places the window.
    ///
    /// The window is placed on the main actor after the call returns, because the view isn't in a window yet
    /// while SwiftUI is still creating it.
    ///
    /// - Parameters:
    ///   - view: The game's view; its window is the one that is watched.
    ///   - controller: The game that is told about focus, sleep, wake, closing and quitting.
    ///   - choice: The launcher's choice; its `startsFullScreen` decides whether the window goes full screen.
    func attach(view: GameView, controller: GameController, choice: LaunchChoice) {
        self.view = view
        self.controller = controller
        let center = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        observe(center, NSWindow.didResignKeyNotification) { $0.focusChanged(isKey: false) }
        observe(center, NSWindow.didBecomeKeyNotification) { $0.focusChanged(isKey: true) }
        observe(center, NSApplication.willTerminateNotification) { coordinator, _ in
            coordinator.controller?.shutDown()
        }
        observe(center, NSWindow.willCloseNotification) { $0.windowWillClose() }
        observe(workspace, NSWorkspace.willSleepNotification) { coordinator, _ in coordinator.controller?.loseFocus() }
        observe(workspace, NSWorkspace.didWakeNotification) { coordinator, _ in coordinator.controller?.didWake() }
        Task { @MainActor in self.placeWindow(fullScreen: choice.startsFullScreen) }
    }

    /// Removes every observer and saves the game's configuration.
    ///
    /// The controller is released afterwards, so later notifications do nothing.
    func detach() {
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
        controller?.saveConfiguration()
        controller = nil
    }

    /// Registers a handler for every notification of one name, whichever object posts it.
    ///
    /// Notifications are handled on the main actor; only the identity of the object they name crosses over.
    ///
    /// - Parameters:
    ///   - center: The notification centre to observe: the default one, or the workspace's.
    ///   - name: The notification to observe.
    ///   - handle: Called on the main actor for each notification, with this coordinator and the identity of
    ///     the notification's object, or `nil` if it has none. It isn't called once the coordinator is gone.
    private func observe(
        _ center: NotificationCenter, _ name: Notification.Name,
        _ handle: @escaping @MainActor (GameWindowCoordinator, ObjectIdentifier?) -> Void
    ) {
        let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
            let object = (notification.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self else { return }
                handle(self, object)
            }
        }
        observers.append((center, observer))
    }

    /// Registers a handler for notifications about this game's window only.
    ///
    /// - Parameters:
    ///   - center: The notification centre to observe.
    ///   - name: The notification to observe.
    ///   - handle: Called on the main actor, with this coordinator, when the notification's object is the
    ///     game view's window.
    private func observe(
        _ center: NotificationCenter, _ name: Notification.Name,
        _ handle: @escaping @MainActor (GameWindowCoordinator) -> Void
    ) {
        observe(center, name) { coordinator, object in
            guard let window = coordinator.view?.window, object == ObjectIdentifier(window) else { return }
            handle(coordinator)
        }
    }

    /// Passes a change of the window's key state to the game.
    ///
    /// Losing key status releases the mouse and every held key and pauses the sound; gaining it resumes them.
    ///
    /// - Parameter isKey: `true` when the window became the key window; `false` when it stopped being it.
    private func focusChanged(isKey: Bool) {
        if isKey {
            controller?.regainFocus()
        } else {
            view?.releaseMouse()
            controller?.loseFocus()
        }
    }

    /// Shuts the game down and stops the view when the game's window is about to close.
    private func windowWillClose() {
        controller?.shutDown()
        view?.stop()
    }

    /// Sizes the window near three times 320 by 200; the view then snaps it to a whole multiple of the
    /// screen.
    ///
    /// The content sits below the title bar, never under it. Borderless full screen is the Mac's own: its own
    /// Space, no title bar, no menu bar.
    ///
    /// Does nothing after the first call, or while the view has no window.
    ///
    /// - Parameter fullScreen: `true` to enter full screen once the window is placed.
    private func placeWindow(fullScreen: Bool) {
        guard !hasPlacedWindow, let window = view?.window else { return }
        hasPlacedWindow = true
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.backgroundColor = .black
        window.styleMask.remove(.fullSizeContentView)
        window.titlebarAppearsTransparent = false
        window.contentMinSize = NSSize(width: 320, height: 200)
        view?.fitWindow(near: NSSize(width: 960, height: 600))
        window.center()
        if fullScreen, !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
    }
}
