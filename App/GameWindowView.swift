// SPDX-License-Identifier: GPL-2.0-or-later
// Window life follows id Software's WinQuake vid_win.c (AppActivate on focus changes) and sys_win.c (quitting
// ends the process).
import AppKit
import QuakeMetalRenderer
import QuakeSoftwareRenderer
import SwiftUI

/// The game window's content: the game view, or why the game could not start.
struct GameWindowView: View {
    let choice: LaunchChoice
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

private struct GameViewRepresentable: NSViewRepresentable {
    let choice: LaunchChoice
    @Binding var failure: String?

    func makeCoordinator() -> GameWindowCoordinator { GameWindowCoordinator() }

    func makeNSView(context: Context) -> GameView {
        let view = GameView(frame: NSRect(x: 0, y: 0, width: 960, height: 600))
        start(choice, in: view, coordinator: context.coordinator, isFirst: true)
        return view
    }

    /// Starts a game in the view. `game` at the console starts the next one in the same window.
    private func start(_ choice: LaunchChoice, in view: GameView, coordinator: GameWindowCoordinator, isFirst: Bool) {
        do {
            let controller = try GameController(choice: choice)
            controller.onQuit = { NSApp.terminate(nil) }
            controller.onSwitchGame = { [weak view] game in
                guard let view else { return }
                var next = choice
                next.game = game
                view.window?.title = GameDataLibrary.title(of: game)
                start(next, in: view, coordinator: coordinator, isFirst: false)
            }
            view.controller = controller
            if isFirst {
                coordinator.attach(view: view, controller: controller, choice: choice)
            } else {
                coordinator.replace(controller: controller)
            }
        } catch {
            view.controller = nil
            let message = String(describing: error)
            Task { @MainActor in failure = message }
        }
    }

    func updateNSView(_ view: GameView, context: Context) {}

    static func dismantleNSView(_ view: GameView, coordinator: GameWindowCoordinator) {
        view.stop()
        coordinator.detach()
    }
}

/// Watches the window and the Mac: focus, sleep and wake, closing and quitting.
@MainActor
final class GameWindowCoordinator {
    private weak var view: GameView?
    private var controller: GameController?
    private var observers: [(NotificationCenter, any NSObjectProtocol)] = []
    private var hasPlacedWindow = false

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

    /// The game in the window changed (`game` at the console).
    func replace(controller: GameController) {
        self.controller = controller
    }

    func detach() {
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
        controller?.saveConfiguration()
        controller = nil
    }

    /// Notifications are handled on the main actor; only the identity of the window they name crosses over.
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

    /// A notification about this game's window only.
    private func observe(
        _ center: NotificationCenter, _ name: Notification.Name,
        _ handle: @escaping @MainActor (GameWindowCoordinator) -> Void
    ) {
        observe(center, name) { coordinator, object in
            guard let window = coordinator.view?.window, object == ObjectIdentifier(window) else { return }
            handle(coordinator)
        }
    }

    private func focusChanged(isKey: Bool) {
        if isKey {
            controller?.regainFocus()
        } else {
            view?.releaseMouse()
            controller?.loseFocus()
        }
    }

    private func windowWillClose() {
        controller?.shutDown()
        view?.stop()
    }

    /// Sizes the window near three times 320 by 200; the view then snaps it to a whole multiple of the screen.
    /// The content sits below the title bar, never under it. Borderless full screen is the Mac's own: its own Space, no
    /// title bar, no menu bar.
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
