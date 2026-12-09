// SPDX-License-Identifier: GPL-2.0-or-later
// What WinQuake does in in_win.c (IN_MouseMove) and view.c (V_DriftPitch) while `+mlook` is held.
import QuakeFoundation
import Testing

@testable import QuakeClient

/// Buttons held for a whole test.
private struct HeldButtons: MoveControls {
    var held: Set<MoveButton>

    func isHeld(_ button: MoveButton) -> Bool { held.contains(button) }
    mutating func keyState(_ button: MoveButton) -> Float { held.contains(button) ? 1 : 0 }
    mutating func takePress(_ button: MoveButton) -> Bool { held.contains(button) }
}

@Suite("Mouse look")
struct MouseLookTests {
    static let frameTime = 1.0 / 60

    /// A signed-on player standing on flat ground, looking 30 degrees up.
    private static func client() throws -> GameClient {
        var client = GameClient(assets: try ClientFixture().assets, source: .localServer)
        client.signOn = GameClient.signedOn
        client.state.isOnGround = true
        client.viewAngles = SIMD3(-30, 0, 0)
        return client
    }

    /// Runs forward for a second, with the mouse moving only on the frames `moves` picks.
    private static func run(
        _ client: inout GameClient, holding held: Set<MoveButton>, moves: (Int) -> Bool
    ) -> [Float] {
        var controls = HeldButtons(held: held)
        let settings = MoveSettings()
        var pitches: [Float] = []
        for frame in 0..<60 {
            let mouse: SIMD2<Float> = moves(frame) ? SIMD2(1, 0) : .zero
            _ = client.makeMove(
                controls: &controls, settings: settings, impulse: 0, frameTime: frameTime, mouse: mouse)
            client.advanceTime(by: frameTime)
            client.driftPitch(settings: settings, frameTime: frameTime)
            pitches.append(client.viewAngles.x)
        }
        return pitches
    }

    @Test("Held mouse look keeps the pitch while running, whether or not the mouse moves")
    func heldMouseLookNeverDrifts() throws {
        for moves: (Int) -> Bool in [{ _ in false }, { $0.isMultiple(of: 3) }, { _ in true }] {
            var client = try Self.client()
            let pitches = Self.run(&client, holding: [.forward, .mouseLook], moves: moves)
            #expect(pitches.allSatisfy { $0 == -30 })
        }
    }

    @Test("Without mouse look the view still levels out after running, as in WinQuake")
    func runningLevelsTheView() throws {
        var client = try Self.client()
        client.stopPitchDrift()  // As a look key leaves it.
        let pitches = Self.run(&client, holding: [.forward]) { _ in false }
        #expect(pitches.last == 0)
    }
}
