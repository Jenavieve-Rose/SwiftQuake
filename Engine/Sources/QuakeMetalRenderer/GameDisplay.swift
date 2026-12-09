// SPDX-License-Identifier: GPL-2.0-or-later
// Both backends draw the same `RenderFrame`; the display shows whichever is chosen, and the choice may change
// between any two frames. WinQuake had one renderer per build (vid_win.c and gl_vidnt.c); here both live
// side by side.
import Metal
import QuakeAssets
import QuakeClient
import QuakeSoftwareRenderer

/// Shows game frames through the software renderer or the Metal renderer, switchable at any frame.
@MainActor
public final class GameDisplay {
    public enum Backend: String, Sendable, CaseIterable {
        case software
        case metal
    }

    /// The renderer the next frame is drawn with.
    public var backend: Backend
    public let metal: MetalRenderer
    public let software: SoftwareRenderer
    private let presenter: PalettePresenter

    public init(assets: GameAssets, backend: Backend = .metal, device: (any MTLDevice)? = nil) throws {
        metal = try MetalRenderer(assets: assets, device: device)
        software = try SoftwareRenderer(assets: assets)
        presenter = try PalettePresenter(device: metal.device)
        self.backend = backend
    }

    /// Both renderers read the same console variables.
    public var settings: RendererSettings {
        get { metal.settings }
        set {
            metal.settings = newValue
            software.settings = newValue
        }
    }

    /// The 2D layer alone, over black, with the game's own palette: the console and menus before a level is
    /// shown, at the chosen backend's screen size.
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

    // The software screen is expanded through the palette on the CPU and drawn into the target by the GPU,
    // on the same Metal 4 queue and frame slots as the Metal renderer's frames, so the two never overtake each
    // other.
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
