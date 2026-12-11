// SPDX-License-Identifier: GPL-2.0-or-later
// Input follows id Software's WinQuake in_win.c (IN_ActivateMouse, IN_DeactivateMouse, IN_MouseMove: the mouse is
// captured only while the keys go to the game) and vid_win.c's AppActivate (keys released when focus is lost).
import AppKit
import QuakeCommands
import QuakeHost
import QuakeMetalRenderer
import QuartzCore

/// The game's view: a Metal layer redrawn at each display refresh, with the keyboard and a captured mouse.
@MainActor
final class GameView: NSView {
    private let metalLayer = CAMetalLayer()
    private lazy var target = LayerPresentationTarget(layer: metalLayer)
    private var displayLink: CADisplayLink?
    private var heldModifiers: NSEvent.ModifierFlags = []
    private var isMouseCaptured = false
    /// The whole-multiple sizing the window has, or nil while it resizes freely.
    private var windowFit: WindowFit?
    private var liveResizeObserver: (any NSObjectProtocol)?
    var controller: GameController? {
        didSet { metalLayer.device = controller?.display.metal.device }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func makeBackingLayer() -> CALayer {
        metalLayer.backgroundColor = NSColor.black.cgColor
        return metalLayer
    }

    override var acceptsFirstResponder: Bool { true }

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

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateBackingScale()
        windowFit = nil
    }

    private func updateBackingScale() {
        metalLayer.contentsScale = window?.backingScaleFactor ?? 2
    }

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

    // CL_TimeDemo_f's "as fast as frames come": frames run back to back until the next refresh is due, then
    // the run loop gets its turn for the keyboard and the window. Frames are shown without waiting for the
    // display, so the frame rate is the renderer's, not the screen's.
    private func runTimedemoFrames(until deadline: CFTimeInterval, isFullScreen: Bool) {
        guard let controller else { return }
        metalLayer.displaySyncEnabled = false
        repeat {
            controller.tick(timestamp: CACurrentMediaTime(), target: target, isFullScreen: isFullScreen)
        } while controller.isTimedemoPlaying && CACurrentMediaTime() < deadline - 0.001
    }

    // VID_SetMode's window side: full screen in the Mac's own way, or a window of the mode's size.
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

    /// A drag that ends between multiples (or a tiled or zoomed window) settles on the nearest one.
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

    func stop() {
        if let liveResizeObserver { NotificationCenter.default.removeObserver(liveResizeObserver) }
        liveResizeObserver = nil
        displayLink?.invalidate()
        displayLink = nil
        releaseMouse()
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            super.keyDown(with: event)
            return
        }
        // WinQuake ignores autorepeat except for the keys that edit text; the host filters by key.
        guard let key = KeyMapping.key(for: event) else { return }
        controller?.enqueue(.key(KeyEvent(key: key, isPressed: true)))
    }

    override func keyUp(with event: NSEvent) {
        guard let key = KeyMapping.key(for: event) else { return }
        controller?.enqueue(.key(KeyEvent(key: key, isPressed: false)))
    }

    override func flagsChanged(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.shift, .control, .option])
        for (flag, key) in KeyMapping.modifiers where flags.contains(flag) != heldModifiers.contains(flag) {
            controller?.enqueue(.key(KeyEvent(key: key, isPressed: flags.contains(flag))))
        }
        heldModifiers = flags
    }

    /// Lets Command shortcuts such as full screen and Quit reach the menus.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        event.modifierFlags.contains(.command) ? super.performKeyEquivalent(with: event) : false
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) { mouseButton(0, isPressed: true) }
    override func mouseUp(with event: NSEvent) { mouseButton(0, isPressed: false) }
    override func rightMouseDown(with event: NSEvent) { mouseButton(1, isPressed: true) }
    override func rightMouseUp(with event: NSEvent) { mouseButton(1, isPressed: false) }
    override func otherMouseDown(with event: NSEvent) { mouseButton(2, isPressed: true) }
    override func otherMouseUp(with event: NSEvent) { mouseButton(2, isPressed: false) }

    override func mouseMoved(with event: NSEvent) { pointerMoved(event) }
    override func mouseDragged(with event: NSEvent) { pointerMoved(event) }
    override func rightMouseDragged(with event: NSEvent) { pointerMoved(event) }
    override func otherMouseDragged(with event: NSEvent) { pointerMoved(event) }

    override func scrollWheel(with event: NSEvent) {
        guard event.scrollingDeltaY != 0, event.phase == [] || event.phase == .changed else { return }
        let key: Key = event.scrollingDeltaY > 0 ? .mouseWheelUp : .mouseWheelDown
        controller?.enqueue(.key(KeyEvent(key: key, isPressed: true)))
        controller?.enqueue(.key(KeyEvent(key: key, isPressed: false)))
    }

    private func mouseButton(_ button: Int, isPressed: Bool) {
        guard isMouseCaptured || !isPressed else { return }
        controller?.enqueue(.key(KeyEvent(key: KeyMapping.mouseKey(button: button), isPressed: isPressed)))
    }

    private func pointerMoved(_ event: NSEvent) {
        guard isMouseCaptured else { return }
        controller?.enqueue(.pointerMotion(SIMD2(Double(event.deltaX), Double(event.deltaY))))
    }

    /// IN_ActivateMouse and IN_DeactivateMouse: the pointer is hidden and held still while the game has the keys
    /// and the window is in front, and given back for the menus, the console and other apps.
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

    func releaseMouse() {
        guard isMouseCaptured else { return }
        CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.unhide()
        isMouseCaptured = false
    }
}
