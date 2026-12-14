// SPDX-License-Identifier: GPL-2.0-or-later
// Both backends draw the same `RenderFrame`; the display shows whichever is chosen, and the choice may change
// between any two frames. WinQuake had one renderer per build (vid_win.c and gl_vidnt.c); here both live
// side by side.
import Metal
import QuakeAssets
import QuakeClient
import QuakeSoftwareRenderer

/// Shows game frames through the software renderer or the Metal renderer, switchable at any frame.
///
/// The display owns both renderers and a ``backend`` that says which one draws the next frame. The Metal
/// renderer draws and presents a frame by itself. The software renderer draws into a CPU framebuffer, which
/// a palette presenter expands through the frame's palette on the GPU, using the Metal renderer's command
/// queue and frame slots so frames from the two never overtake each other. Both read the same
/// ``settings``.
///
/// ```swift
/// let display = try GameDisplay(assets: assets, backend: .software)
/// try display.show(frame, on: target)
/// display.backend = .metal
/// try display.show(frame, on: target)
/// ```
@MainActor
public final class GameDisplay {
    /// The renderer that draws a frame.
    ///
    /// ``GameDisplay/backend`` holds the current choice, and it may change between any two frames.
    ///
    /// ```swift
    /// display.backend = .software
    /// ```
    public enum Backend: String, Sendable, CaseIterable {
        /// The software renderer, a port of WinQuake's, drawing on the CPU.
        case software

        /// The Metal renderer, drawing on the GPU.
        case metal
    }

    /// The renderer the next frame is drawn with.
    public var backend: Backend
    /// The Metal renderer, used when ``backend`` is ``Backend/metal``.
    public let metal: MetalRenderer

    /// The software renderer, used when ``backend`` is ``Backend/software``.
    public let software: SoftwareRenderer

    /// Expands the software framebuffer through the palette and draws it into the target on the GPU.
    private let presenter: PalettePresenter

    /// Creates a display with both renderers.
    ///
    /// - Parameters:
    ///   - assets: The game's assets, which both renderers read.
    ///   - backend: The renderer that draws the first frame.
    ///   - device: The Metal device to use, or `nil` to let ``MetalRenderer`` choose one.
    /// - Throws: Whatever the Metal renderer, the software renderer or the palette presenter throws when it
    ///   can't be made.
    public init(assets: GameAssets, backend: Backend = .metal, device: (any MTLDevice)? = nil) throws {
        metal = try MetalRenderer(assets: assets, device: device)
        software = try SoftwareRenderer(assets: assets)
        presenter = try PalettePresenter(device: metal.device)
        self.backend = backend
    }

    /// The console variables both renderers read.
    ///
    /// Setting the value sets it on both renderers, so switching ``backend`` doesn't change the settings.
    public var settings: RendererSettings {
        get { metal.settings }
        set {
            metal.settings = newValue
            software.settings = newValue
        }
    }

    /// Draws the 2D layer alone, over black, with the game's own palette, and shows it on `target`.
    ///
    /// This is the console and menus before a level is shown, at the chosen backend's screen size.
    ///
    /// ```swift
    /// try display.showScreen(hud, palette: palette, on: target)
    /// ```
    ///
    /// - Parameters:
    ///   - hud: The console, menu and status state to draw.
    ///   - palette: The game's palette, 256 colours of three bytes each.
    ///   - target: Where the picture is shown.
    /// - Returns: Whether the picture was drawn and shown, or why it wasn't.
    /// - Throws: Whatever the chosen renderer throws when it can't encode or commit the frame.
    @discardableResult
    public func showScreen(_ hud: HUDState, palette: [UInt8], on target: any PresentationTarget) throws -> FrameOutcome
    {
        if backend == .metal { return try metal.renderScreen(hud, palette: palette, to: target) }
        return try present(label: "Screen", on: target) {
            software.renderScreen(hud)
            return palette
        }
    }

    /// Draws `frame` with the current backend and shows it on `target`.
    ///
    /// ```swift
    /// if try display.show(frame, on: target) == .rendered { framesShown += 1 }
    /// ```
    ///
    /// - Parameters:
    ///   - frame: The frame to draw.
    ///   - target: Where the picture is shown.
    /// - Returns: Whether the frame was drawn and shown, or why it wasn't.
    /// - Throws: Whatever the chosen renderer throws when it can't encode or commit the frame.
    @discardableResult
    public func show(_ frame: RenderFrame, on target: any PresentationTarget) throws -> FrameOutcome {
        switch backend {
        case .metal:
            return try metal.render(frame, to: target)
        case .software:
            return try present(label: "Software frame \(frame.number)", on: target) {
                software.render(frame)
                return frame.palette
            }
        }
    }

    /// Draws a software-rendered picture into `target` on the Metal renderer's queue.
    ///
    /// The software screen is expanded through the palette and drawn into the target by the GPU, on the same
    /// Metal 4 queue and frame slots as the Metal renderer's frames, so the two never overtake each other.
    ///
    /// - Parameters:
    ///   - label: The name the frame's command buffer shows in GPU captures.
    ///   - target: Where the picture is shown.
    ///   - draw: Called once, after a frame slot is taken; it draws into the software framebuffer.
    ///     It returns the palette to show the picture through.
    /// - Returns: ``FrameOutcome/skippedBusy`` when every frame slot is in flight,
    ///   ``FrameOutcome/noDrawable`` when the target has nothing to draw into, and otherwise
    ///   ``FrameOutcome/rendered``.
    /// - Throws: `MetalRendererError.unavailable` when the Metal renderer can't begin the frame.
    private func present(label: String, on target: any PresentationTarget, draw: () -> [UInt8]) throws
        -> FrameOutcome
    {
        guard let frame = try metal.commands.beginFrame(label: label) else { return .skippedBusy }
        var drawable: (any MTLDrawable)?
        defer {
            metal.commands.commit(
                frame, residency: [presenter.residencySet, target.residencySet], holding: presenter.resources,
                drawable: drawable)
        }
        let palette = draw()
        presenter.upload(software.framebuffer, palette: palette)
        guard let texture = target.nextTexture() else { return .noDrawable }
        presenter.encode(into: frame.buffer, target: texture, layout: target.layout)
        drawable = target.takeDrawable()
        return .rendered
    }
}
