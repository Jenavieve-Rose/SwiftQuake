// SPDX-License-Identifier: GPL-2.0-or-later
// Camera placement follows id Software's WinQuake view.c (V_CalcRefdef, V_CalcBob, V_CalcViewRoll,
// V_CalcIntermissionRefdef, CalcGunAngle, V_BoundOffsets) at the stock cvar values.
import Foundation
import simd

/// Places the camera and the view weapon each frame, and blends the palette tints.
///
/// It keeps the state WinQuake's view.c holds in statics: the smoothed step height, the damage kick and
/// the last camera, which stays put while the game is paused. The client owns one (`GameClient.view`),
/// calls ``update(_:player:)`` once a frame, and reads ``camera``, ``weapon`` and ``palette`` afterwards.
/// The bob, roll, bounding and vector helpers are in `ViewCalculator+Motion.swift`.
///
/// ```swift
/// var view = ViewCalculator()
/// view.update(input, player: &player)
/// let eye = view.camera.origin
/// ```
struct ViewCalculator: Sendable {
    /// What the frame needs from the client to place the view.
    ///
    /// `GameClient` fills one from its state each frame (`GameClient/viewInput(delta:)`).
    struct Input {
        /// The client's clock, in seconds.
        var time: Double

        /// The client's clock one server message earlier, in seconds.
        ///
        /// ``ViewCalculator/smoothStairs(_:player:view:gun:)`` uses `time - oldTime` as the time the eye
        /// has had to climb.
        var oldTime: Double

        /// The duration of the host frame, in seconds; it counts down the damage kick.
        var delta: Double

        /// Where the player is looking: pitch in `x`, yaw in `y` and roll in `z`, in degrees.
        var viewAngles: SIMD3<Float>

        /// The player's velocity, in world units a second.
        var velocity: SIMD3<Float>

        /// The kick the server adds to the view angles, in degrees, as for a recoil.
        var punchAngles: SIMD3<Float>

        /// How far the eye is above the player's origin, in world units.
        var viewHeight: Float

        /// A Boolean value that indicates whether the player is standing on the ground.
        var isOnGround: Bool

        /// A Boolean value that indicates whether the game is paused; a paused game keeps the last camera.
        var isPaused: Bool

        /// The kind of intermission the game is showing, or `nil` during play.
        var intermission: IntermissionKind?

        /// The player's status values; the view reads the health, the weapon model and its frame.
        var stats: ClientStats
    }

    // Stock cvar values: cl_bob, cl_bobcycle, cl_bobup, cl_rollangle, cl_rollspeed, v_kicktime.

    /// The bob's size for each unit of horizontal speed (`cl_bob`).
    static let bobScale: Float = 0.02

    /// The length of one bob cycle, in seconds (`cl_bobcycle`).
    static let bobCycle: Float = 0.6

    /// The fraction of a bob cycle spent rising (`cl_bobup`).
    static let bobUp: Float = 0.5

    /// The largest lean into sideways motion, in degrees (`cl_rollangle`).
    static let rollAngle: Float = 2

    /// The sideways speed at which the lean reaches ``rollAngle``, in world units a second
    /// (`cl_rollspeed`).
    static let rollSpeed: Float = 200

    /// How long a damage kick lasts, in seconds (`v_kicktime`).
    static let kickTime: Float = 0.5

    /// The factor that turns a hit's strength and direction into degrees of kick; the stock `v_kickroll`
    /// and `v_kickpitch` values.
    static let kickScale: Float = 0.6

    /// Screen lines left for the 3D view at viewsize 100, above the status bar, out of 200.
    static let viewHeightWithStatusBar: Float = 152

    /// The size of WinQuake's base screen, in pixels: 320 wide and 200 high.
    static let screenSize = SIMD2<Float>(320, 200)

    /// The camera the frame is drawn from.
    ///
    /// ``update(_:player:)`` replaces it each frame, except while the game is paused.
    private(set) var camera = Camera()

    /// The view weapon's pose, or `nil` when the player holds none or an intermission is showing.
    private(set) var weapon: EntityPose?

    /// The height the eye climbs steps at, in world units; it follows the player's origin `z` up.
    private var smoothedStepHeight: Float = 0

    /// How much of the damage kick is left, in seconds; 0 when there is none.
    private var kickTimeLeft: Float = 0

    /// The roll the damage kick adds at its start, in degrees; it fades out over ``kickTime``.
    private var kickRoll: Float = 0

    /// The pitch the damage kick adds at its start, in degrees; it fades out over ``kickTime``.
    private var kickPitch: Float = 0

    /// The palette tints the client blends over the base palette.
    var palette = PaletteBlender()

    /// Resets the palette tints for a new level.
    mutating func levelStarted() {
        palette.levelStarted()
    }

    /// Sets the open-air tint, as the `v_cshift` command does (`V_cshift_f`).
    ///
    /// - Parameter words: The command's arguments after its name, as the console split them.
    mutating func setEmptyShift(words: ArraySlice<String>) {
        palette.setEmptyShift(words: words)
    }

    /// Starts the view kick of a hit (`V_ParseDamage`): roll and pitch away from the side the damage came from.
    ///
    /// The roll scales with how far to the viewer's right the source is and the pitch with how far ahead,
    /// each by `strength` and ``kickScale``. The kick then fades out over ``kickTime`` seconds.
    ///
    /// ```swift
    /// view.kick(strength: 20, from: attacker.origin, viewer: playerPose)
    /// ```
    ///
    /// - Parameters:
    ///   - strength: The size of the hit: half the armour and health damage, at least 10.
    ///   - source: Where the damage came from, in world units.
    ///   - viewer: The view entity's pose; its origin and angles say which way the source lies.
    mutating func kick(strength: Float, from source: SIMD3<Float>, viewer: EntityPose) {
        let direction = Self.normalized(source - viewer.origin)
        let axes = AngleMath.axes(of: viewer.angles)
        kickRoll = strength * dot(direction, axes.right) * Self.kickScale
        kickPitch = strength * dot(direction, axes.forward) * Self.kickScale
        kickTimeLeft = Self.kickTime
    }

    /// Places the camera and weapon for this frame (`V_CalcRefdef`).
    ///
    /// During an intermission the camera sways gently over the player's origin and there is no weapon.
    /// While the game is paused the last camera stays. Otherwise the camera is placed from the player's
    /// eye with the bob, roll, damage kick, punch and stair smoothing. In every case the camera's field
    /// of view is set: 90 degrees across, and a height that matches the 3D view's shape (the full
    /// 320 by 200 screen during an intermission, 320 by 152 otherwise).
    ///
    /// ```swift
    /// view.update(viewInput(delta: delta), player: &player)
    /// ```
    ///
    /// - Parameters:
    ///   - input: The client's state for the frame.
    ///   - player: The view entity's pose. Its pitch and yaw are set to follow the view, and its
    ///     angles are those the view weapon and the player's own model use.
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

    /// Returns the slow idle sway of the intermission camera (`V_CalcIntermissionRefdef` with `V_AddIdle(1)`).
    ///
    /// - Parameters:
    ///   - player: The view entity's pose; the camera sits at its origin and starts at its angles.
    ///   - time: The client's clock, in seconds.
    /// - Returns: A camera that swings a fraction of a degree on each axis as `time` passes.
    private static func intermissionCamera(player: EntityPose, time: Double) -> Camera {
        let sway = SIMD3(Float(sin(time * 1) * 0.3), Float(sin(time * 2) * 0.3), Float(sin(time * 0.5) * 0.1))
        return Camera(origin: player.origin, angles: player.angles + sway)
    }

    /// Places the camera and weapon for a frame of play.
    ///
    /// The eye is the player's origin raised by the view height and the bob. The roll, damage kick,
    /// death roll and punch angles are added to its angles, and the eye is bounded to the player's box.
    /// The weapon follows the eye with a smaller bob, and both rise smoothly up steps.
    ///
    /// - Parameters:
    ///   - input: The client's state for the frame.
    ///   - player: The view entity's pose; its pitch and yaw are set from the view angles.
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
    ///
    /// The step height rises at 80 units a second towards the player's origin and is held within 12
    /// units of it. The difference is taken off the eye and the weapon.
    ///
    /// - Parameters:
    ///   - input: The client's state for the frame.
    ///   - player: The view entity's pose; its origin `z` is the height to reach.
    ///   - view: The camera to lower, which `placeCamera` has placed.
    ///   - gun: The weapon pose to lower by the same amount.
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
