// SPDX-License-Identifier: GPL-2.0-or-later
// Input follows id Software's WinQuake in_win.c (IN_ActivateMouse, IN_DeactivateMouse, IN_MouseMove: the mouse is
// captured only while the keys go to the game) and vid_win.c's AppActivate (keys released when focus is lost).
import AppKit
import QuakeCommands
import QuakeHost
import QuakeMetalRenderer
import QuartzCore

/// The game's view: a Metal layer redrawn at each display refresh, with the keyboard and a captured mouse.
///
/// The view is backed by a `CAMetalLayer`, which the ``GameController``'s renderers draw into through a
/// presentation target. Once it is in a window, a display link calls ``step(_:)`` each refresh, which ticks
/// the controller, carries out any window change the controller asked for, and captures or releases the
/// mouse depending on where typed keys go. Keyboard, mouse and scroll events become `InputEvent` values that
/// are queued on the controller; Command shortcuts are passed on to the menus instead.
///
/// ```swift
/// let view = GameView(frame: NSRect(x: 0, y: 0, width: 960, height: 600))
/// view.controller = controller
/// // When the window closes:
/// view.stop()
/// ```
@MainActor
final class GameView: NSView {
    /// The layer the game draws into, which is also the view's backing layer.
    private let metalLayer = CAMetalLayer()

    /// The target the controller draws on, wrapping ``metalLayer``.
    private lazy var target = LayerPresentationTarget(layer: metalLayer)

    /// The link that calls ``step(_:)`` at each display refresh, or `nil` while the view isn't in a window.
    private var displayLink: CADisplayLink?

    /// The Shift, Control and Option flags that were down at the last modifier change.
    private var heldModifiers: NSEvent.ModifierFlags = []

    /// A Boolean value that indicates whether the pointer is hidden and held still for the game.
    private var isMouseCaptured = false

    /// The whole-multiple sizing the window has, or nil while it resizes freely.
    private var windowFit: WindowFit?

    /// The observer that settles the window on a whole multiple when a drag ends.
    private var liveResizeObserver: (any NSObjectProtocol)?

    /// The game this view shows, and sends events to.
    ///
    /// Setting it gives the layer the controller's Metal device.
    var controller: GameController? {
        didSet { metalLayer.device = controller?.display.metal.device }
    }

    /// Creates a view with the given frame, backed by a layer.
    ///
    /// - Parameter frame: The view's frame in its superview.
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    /// Creates nothing and returns `nil`.
    ///
    /// This initializer isn't available, because the view is made in code.
    ///
    /// - Parameter coder: Unused.
    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// Returns the Metal layer, with a black background, as the view's backing layer.
    ///
    /// - Returns: ``metalLayer``.
    override func makeBackingLayer() -> CALayer {
        metalLayer.backgroundColor = NSColor.black.cgColor
        return metalLayer
    }

    /// A Boolean value that indicates whether the view takes keyboard events; it always does.
    override var acceptsFirstResponder: Bool { true }

    /// Starts the display link and live-resize observer when the view joins a window, and stops them when it leaves.
    ///
    /// The view becomes the window's first responder. When it has no window, the mouse is released.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        displayLink?.invalidate()
        displayLink = nil
        if let liveResizeObserver { NotificationCenter.default.removeObserver(liveResizeObserver) }
        liveResizeObserver = nil
        guard let window else {
            releaseMouse()
            return
        }
        updateBackingScale()
        windowFit = nil
        observeLiveResize(of: window)
        window.makeFirstResponder(self)
        let link = displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    /// Updates the layer's scale when the window moves to a display with a different scale, and forgets the
    /// window's whole-multiple sizing so it is worked out again.
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateBackingScale()
        windowFit = nil
    }

    /// Sets the layer's contents scale to the window's backing scale factor, or 2 without a window.
    private func updateBackingScale() {
        metalLayer.contentsScale = window?.backingScaleFactor ?? 2
    }

    /// Runs one display refresh: ticks the controller, then fits the window and carries out its window request.
    ///
    /// While a timedemo plays, frames run back to back instead of once per refresh. At the end the mouse is
    /// captured or released to match where the game's keys go.
    ///
    /// - Parameter link: The display link that fired, whose timestamp is the refresh's time.
    @objc private func step(_ link: CADisplayLink) {
        guard let controller else { return }
        let isFullScreen = window?.styleMask.contains(.fullScreen) == true
        if controller.isTimedemoPlaying {
            runTimedemoFrames(until: link.targetTimestamp, isFullScreen: isFullScreen)
        } else {
            metalLayer.displaySyncEnabled = true
            controller.tick(timestamp: link.timestamp, target: target, isFullScreen: isFullScreen)
        }
        updateWindowFit(isFullScreen: isFullScreen)
        if let request = controller.windowRequest {
            controller.windowRequest = nil
            perform(request, isFullScreen: isFullScreen)
        }
        updateMouseCapture(wantsGame: controller.keyDestination == .game)
    }

    /// Runs a timedemo's frames back to back until the next refresh is due.
    ///
    /// This is `CL_TimeDemo_f`'s "as fast as frames come". After it the run loop gets its turn for the
    /// keyboard and the window.
    ///
    /// Frames are shown without waiting for the display, so the frame rate is the renderer's, not the screen's.
    ///
    /// - Parameters:
    ///   - deadline: The time the next refresh is due, on the `CACurrentMediaTime()` clock. Frames stop a
    ///     millisecond before it.
    ///   - isFullScreen: Whether the window is full screen now.
    private func runTimedemoFrames(until deadline: CFTimeInterval, isFullScreen: Bool) {
        guard let controller else { return }
        metalLayer.displaySyncEnabled = false
        repeat {
            controller.tick(timestamp: CACurrentMediaTime(), target: target, isFullScreen: isFullScreen)
        } while controller.isTimedemoPlaying && CACurrentMediaTime() < deadline - 0.001
    }

    /// Carries out a window change, the window's side of `VID_SetMode`.
    ///
    /// The change is to or from full screen in the Mac's own way, or to a window of the mode's size. A
    /// windowed request leaves full screen first, fits the window near the requested size and centres it.
    ///
    /// - Parameters:
    ///   - request: The change the controller asked for.
    ///   - isFullScreen: Whether the window is full screen now.
    private func perform(_ request: WindowRequest, isFullScreen: Bool) {
        guard let window else { return }
        switch request {
        case .fullScreen(let wanted):
            if wanted != isFullScreen { window.toggleFullScreen(nil) }
        case .windowed(let width, let height):
            if isFullScreen { window.toggleFullScreen(nil) }
            fitWindow(near: NSSize(width: width, height: height))
            window.center()
        }
    }

    // MARK: Window size

    /// Keeps a window's content a whole multiple of the screen's shown size: the resize handle steps by one
    /// multiple, and a new screen size snaps the window to the nearest one.
    ///
    /// When the controller has no ``GameController/windowUnit``, the window resizes freely again.
    ///
    /// - Parameter isFullScreen: Whether the window is full screen now; a full-screen window isn't resized.
    private func updateWindowFit(isFullScreen: Bool) {
        guard let window, let unit = controller?.windowUnit else {
            if windowFit != nil, let window {
                window.contentResizeIncrements = NSSize(width: 1, height: 1)
                window.contentMinSize = WindowFit.minimumSize
            }
            windowFit = nil
            return
        }
        let fit = WindowFit(pixelWidth: unit.width, pixelHeight: unit.height, backingScale: window.backingScaleFactor)
        guard fit != windowFit else { return }
        windowFit = fit
        window.contentMinSize = fit.size(multiple: fit.smallestMultiple)
        window.contentResizeIncrements = fit.unit
        if !isFullScreen { fitWindow(near: window.contentLayoutRect.size) }
    }

    /// Sizes the window to the whole multiple nearest `size` that fits on its screen, keeping its top-left corner.
    ///
    /// Without a whole-multiple sizing, or in full screen, the content is simply set to `size`.
    ///
    /// - Parameter size: The wanted content size, in points.
    func fitWindow(near size: NSSize) {
        guard let window, let fit = windowFit, !window.styleMask.contains(.fullScreen) else {
            window?.setContentSize(size)
            return
        }
        let screenFrame = (window.screen ?? NSScreen.main)?.visibleFrame ?? window.frame
        let space = window.contentRect(forFrameRect: screenFrame).size
        let content = fit.size(multiple: fit.multiple(near: size, fitting: space))
        guard content != window.contentLayoutRect.size else { return }
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: content))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(window.constrainFrameRect(frame, to: window.screen), display: true)
    }

    /// Starts watching for the end of a live resize, to settle the window on the nearest whole multiple.
    ///
    /// A drag can end between multiples, and so can a tiled or zoomed window.
    ///
    /// - Parameter window: The window whose end of a live resize is watched.
    private func observeLiveResize(of window: NSWindow) {
        liveResizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didEndLiveResizeNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let window = self.window else { return }
                self.fitWindow(near: window.contentLayoutRect.size)
            }
        }
    }

    /// Stops the display link and the live-resize observer, and gives the mouse back.
    func stop() {
        if let liveResizeObserver { NotificationCenter.default.removeObserver(liveResizeObserver) }
        liveResizeObserver = nil
        displayLink?.invalidate()
        displayLink = nil
        releaseMouse()
    }

    // MARK: Keyboard

    /// Queues a key press for the game, unless Command is held, which goes to the menus.
    ///
    /// - Parameter event: The key event. A key with no Quake equivalent is ignored.
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            super.keyDown(with: event)
            return
        }
        // WinQuake ignores autorepeat except for the keys that edit text; the host filters by key.
        guard let key = KeyMapping.key(for: event) else { return }
        controller?.enqueue(.key(KeyEvent(key: key, isPressed: true)))
    }

    /// Queues a key release for the game.
    ///
    /// - Parameter event: The key event. A key with no Quake equivalent is ignored.
    override func keyUp(with event: NSEvent) {
        guard let key = KeyMapping.key(for: event) else { return }
        controller?.enqueue(.key(KeyEvent(key: key, isPressed: false)))
    }

    /// Queues a press or release for each of Shift, Control and Option whose state changed.
    ///
    /// - Parameter event: The modifier-change event.
    override func flagsChanged(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.shift, .control, .option])
        for (flag, key) in KeyMapping.modifiers where flags.contains(flag) != heldModifiers.contains(flag) {
            controller?.enqueue(.key(KeyEvent(key: key, isPressed: flags.contains(flag))))
        }
        heldModifiers = flags
    }

    /// Lets Command shortcuts such as full screen and Quit reach the menus.
    ///
    /// - Parameter event: The key-equivalent event.
    /// - Returns: The superclass's answer when Command is held; otherwise, `false`, so the game gets the key.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        event.modifierFlags.contains(.command) ? super.performKeyEquivalent(with: event) : false
    }

    // MARK: Mouse

    /// Queues a press of the first mouse button.
    ///
    /// - Parameter event: The mouse event. Only its kind matters.
    override func mouseDown(with event: NSEvent) { mouseButton(0, isPressed: true) }

    /// Queues a release of the first mouse button.
    ///
    /// - Parameter event: The mouse event. Only its kind matters.
    override func mouseUp(with event: NSEvent) { mouseButton(0, isPressed: false) }

    /// Queues a press of the second mouse button.
    ///
    /// - Parameter event: The mouse event. Only its kind matters.
    override func rightMouseDown(with event: NSEvent) { mouseButton(1, isPressed: true) }

    /// Queues a release of the second mouse button.
    ///
    /// - Parameter event: The mouse event. Only its kind matters.
    override func rightMouseUp(with event: NSEvent) { mouseButton(1, isPressed: false) }

    /// Queues a press of the third mouse button.
    ///
    /// - Parameter event: The mouse event. Only its kind matters.
    override func otherMouseDown(with event: NSEvent) { mouseButton(2, isPressed: true) }

    /// Queues a release of the third mouse button.
    ///
    /// - Parameter event: The mouse event. Only its kind matters.
    override func otherMouseUp(with event: NSEvent) { mouseButton(2, isPressed: false) }

    /// Queues the pointer's movement while the mouse is captured.
    ///
    /// - Parameter event: The event whose horizontal and vertical deltas are queued.
    override func mouseMoved(with event: NSEvent) { pointerMoved(event) }

    /// Queues the pointer's movement while the mouse is captured and the first button is down.
    ///
    /// - Parameter event: The event whose horizontal and vertical deltas are queued.
    override func mouseDragged(with event: NSEvent) { pointerMoved(event) }

    /// Queues the pointer's movement while the mouse is captured and the second button is down.
    ///
    /// - Parameter event: The event whose horizontal and vertical deltas are queued.
    override func rightMouseDragged(with event: NSEvent) { pointerMoved(event) }

    /// Queues the pointer's movement while the mouse is captured and another button is down.
    ///
    /// - Parameter event: The event whose horizontal and vertical deltas are queued.
    override func otherMouseDragged(with event: NSEvent) { pointerMoved(event) }

    /// Queues a press and release of the mouse wheel key for each scroll step.
    ///
    /// The up key is used for a positive vertical delta and the down key for a negative one. Momentum
    /// scrolling after a gesture ends is ignored.
    ///
    /// - Parameter event: The scroll event.
    override func scrollWheel(with event: NSEvent) {
        guard event.scrollingDeltaY != 0, event.phase == [] || event.phase == .changed else { return }
        let key: Key = event.scrollingDeltaY > 0 ? .mouseWheelUp : .mouseWheelDown
        controller?.enqueue(.key(KeyEvent(key: key, isPressed: true)))
        controller?.enqueue(.key(KeyEvent(key: key, isPressed: false)))
    }

    /// Queues a mouse button press or release.
    ///
    /// A press is ignored unless the mouse is captured, so clicking the window to bring it forward doesn't
    /// fire. A release always goes through, so a button can't stay down.
    ///
    /// - Parameters:
    ///   - button: The button number, from 0 for the first.
    ///   - isPressed: `true` for a press, `false` for a release.
    private func mouseButton(_ button: Int, isPressed: Bool) {
        guard isMouseCaptured || !isPressed else { return }
        controller?.enqueue(.key(KeyEvent(key: KeyMapping.mouseKey(button: button), isPressed: isPressed)))
    }

    /// Queues the event's pointer movement, as it is, when the mouse is captured.
    ///
    /// - Parameter event: The mouse-moved or dragged event, whose horizontal and vertical deltas are used.
    private func pointerMoved(_ event: NSEvent) {
        guard isMouseCaptured else { return }
        controller?.enqueue(.pointerMotion(SIMD2(Double(event.deltaX), Double(event.deltaY))))
    }

    /// Captures or releases the mouse, as `IN_ActivateMouse` and `IN_DeactivateMouse` do.
    ///
    /// The pointer is hidden and held still while the game has the keys and the window is in front, and given
    /// back for the menus, the console and other apps.
    ///
    /// - Parameter wantsGame: Whether the game's keys go to the game rather than a menu or the console.
    private func updateMouseCapture(wantsGame: Bool) {
        let wanted = wantsGame && window?.isKeyWindow == true && NSApp.isActive
        guard wanted != isMouseCaptured else { return }
        if wanted {
            NSCursor.hide()
            CGAssociateMouseAndMouseCursorPosition(0)
            window?.acceptsMouseMovedEvents = true
            isMouseCaptured = true
        } else {
            releaseMouse()
        }
    }

    /// Shows the pointer and reconnects it to the mouse, if the game has captured it.
    func releaseMouse() {
        guard isMouseCaptured else { return }
        CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.unhide()
        isMouseCaptured = false
    }
}
