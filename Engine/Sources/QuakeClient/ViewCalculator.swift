// SPDX-License-Identifier: GPL-2.0-or-later
// Camera placement follows id Software's WinQuake view.c (V_CalcRefdef, V_CalcBob, V_CalcViewRoll,
// V_CalcIntermissionRefdef, CalcGunAngle, V_BoundOffsets) at the stock cvar values.
import Foundation
import simd

/// Places the camera and the view weapon each frame, and blends the palette tints.
///
/// It keeps the state WinQuake's view.c holds in statics: the smoothed step height, the damage kick and
/// the last camera, which stays put while the game is paused.
struct ViewCalculator: Sendable {
    /// What the frame needs from the client to place the view.
    struct Input {
        var time: Double
        var oldTime: Double
        var delta: Double
        var viewAngles: SIMD3<Float>
        var velocity: SIMD3<Float>
        var punchAngles: SIMD3<Float>
        var viewHeight: Float
        var isOnGround: Bool
        var isPaused: Bool
        var intermission: IntermissionKind?
        var stats: ClientStats
    }

    // Stock cvar values: cl_bob, cl_bobcycle, cl_bobup, cl_rollangle, cl_rollspeed, v_kicktime.
    static let bobScale: Float = 0.02
    static let bobCycle: Float = 0.6
    static let bobUp: Float = 0.5
    static let rollAngle: Float = 2
    static let rollSpeed: Float = 200
    static let kickTime: Float = 0.5
    static let kickScale: Float = 0.6
    /// Screen lines left for the 3D view at viewsize 100, above the status bar, out of 200.
    static let viewHeightWithStatusBar: Float = 152
    static let screenSize = SIMD2<Float>(320, 200)

    private(set) var camera = Camera()
    private(set) var weapon: EntityPose?
    private var smoothedStepHeight: Float = 0
    private var kickTimeLeft: Float = 0
    private var kickRoll: Float = 0
    private var kickPitch: Float = 0
    var palette = PaletteBlender()

    mutating func levelStarted() {
        palette.levelStarted()
    }

    mutating func setEmptyShift(words: ArraySlice<String>) {
        palette.setEmptyShift(words: words)
    }

    /// The view kick of a hit (`V_ParseDamage`): roll and pitch away from the side the damage came from.
    mutating func kick(strength: Float, from source: SIMD3<Float>, viewer: EntityPose) {
        let direction = Self.normalized(source - viewer.origin)
        let axes = AngleMath.axes(of: viewer.angles)
        kickRoll = strength * dot(direction, axes.right) * Self.kickScale
        kickPitch = strength * dot(direction, axes.forward) * Self.kickScale
        kickTimeLeft = Self.kickTime
    }

    /// Places the camera for this frame. `player` is the view entity; its pitch and yaw follow the view.
    mutating func update(_ input: Input, player: inout EntityPose) {
        if input.intermission != nil {
            camera = Self.intermissionCamera(player: player, time: input.time)
            weapon = nil
        } else if !input.isPaused {
            placeCamera(input, player: &player)
        }
        let height = input.intermission == nil ? Self.viewHeightWithStatusBar : Self.screenSize.y
        camera.fieldOfView = SIMD2(90, Float(atan(Double(height / Self.screenSize.x)) * 360 / Double.pi))
    }

    /// The slow idle sway of the intermission camera (`V_CalcIntermissionRefdef` with `V_AddIdle(1)`).
    private static func intermissionCamera(player: EntityPose, time: Double) -> Camera {
        let sway = SIMD3(Float(sin(time * 1) * 0.3), Float(sin(time * 2) * 0.3), Float(sin(time * 0.5) * 0.1))
        return Camera(origin: player.origin, angles: player.angles + sway)
    }

    private mutating func placeCamera(_ input: Input, player: inout EntityPose) {
        player.angles.y = input.viewAngles.y
        player.angles.x = -input.viewAngles.x
        let bob = Self.bob(time: input.time, velocity: input.velocity)
        var view = Camera(origin: player.origin, angles: input.viewAngles)
        view.origin.z += input.viewHeight + bob
        // Keep the eye off exact plane boundaries.
        view.origin += SIMD3(repeating: 1.0 / 32)
        view.angles.z += Self.roll(angles: player.angles, velocity: input.velocity)
        if kickTimeLeft > 0 {
            view.angles.z += kickTimeLeft / Self.kickTime * kickRoll
            view.angles.x += kickTimeLeft / Self.kickTime * kickPitch
            kickTimeLeft -= Float(input.delta)
        }
        if input.stats[.health] <= 0 { view.angles.z = 80 }  // Dead: lie on the side.
        view.origin = Self.bounded(view.origin, around: player.origin)

        var gun = EntityPose(id: player.id)
        gun.model = input.stats[.weapon]
        gun.frame = input.stats[.weaponFrame]
        gun.angles = SIMD3(-view.angles.x, view.angles.y, input.viewAngles.z)
        let forward = AngleMath.axes(of: SIMD3(-player.angles.x, player.angles.y, player.angles.z)).forward
        gun.origin = player.origin
        gun.origin.z += input.viewHeight
        gun.origin += forward * bob * 0.4
        gun.origin.z += bob + 2  // The stock viewsize of 100 raises the gun two units.
        view.angles += input.punchAngles
        smoothStairs(input, player: player, view: &view, gun: &gun)
        camera = view
        weapon = gun.model == 0 ? nil : gun
    }

    /// Eases the eye up steps instead of jumping, while the player stands on the ground.
    private mutating func smoothStairs(_ input: Input, player: EntityPose, view: inout Camera, gun: inout EntityPose) {
        guard input.isOnGround, player.origin.z - smoothedStepHeight > 0 else {
            smoothedStepHeight = player.origin.z
            return
        }
        let stepTime = max(0, Float(input.time - input.oldTime))
        smoothedStepHeight += stepTime * 80
        smoothedStepHeight = min(smoothedStepHeight, player.origin.z)
        smoothedStepHeight = max(smoothedStepHeight, player.origin.z - 12)
        view.origin.z += smoothedStepHeight - player.origin.z
        gun.origin.z += smoothedStepHeight - player.origin.z
    }
}
