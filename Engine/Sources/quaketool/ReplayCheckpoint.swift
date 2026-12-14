// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// The client state the C reference prints at a checkpoint frame, as JSON for `verify_replay.py`.
///
/// ``ReplayCapture`` makes one from the ``RenderFrame`` the demo player produced and the ``GameClient`` that
/// made it, and writes ``encoded()`` to `frame-NNNNNN.json`. The vectors are flattened to arrays of three
/// numbers so that the file has the same shape as the C reference's. The keys are sorted, so two runs of
/// the same demo give identical files.
///
/// ```swift
/// let checkpoint = ReplayCheckpoint(frame: frame, client: player.client)
/// try checkpoint.encoded().write(to: URL(filePath: "frame-000032.json"))
/// ```
struct ReplayCheckpoint: Encodable {
    /// The view the frame is drawn from.
    ///
    /// It is the frame's camera with its vectors flattened to arrays, and it appears as ``camera`` in the
    /// checkpoint. Only the horizontal field of view is kept, because the renderers read only that.
    ///
    /// ```swift
    /// let record = ReplayCheckpoint.CameraRecord(origin: [0, 0, 22], angles: [0, 90, 0], fieldOfViewX: 90)
    /// ```
    struct CameraRecord: Encodable {
        /// The eye position as x, y, z in world units.
        var origin: [Float]

        /// The view's pitch, yaw and roll in degrees.
        var angles: [Float]

        /// The horizontal field of view in degrees.
        var fieldOfViewX: Float
    }

    /// One entity's pose, as ``EntityPose`` has it.
    ///
    /// It appears in ``entities`` for each entity drawn and in ``weapon`` for the view weapon. Only the
    /// fields the C reference prints are kept.
    ///
    /// ```swift
    /// let record = ReplayCheckpoint.PoseRecord(EntityPose(id: 12))
    /// ```
    struct PoseRecord: Encodable {
        /// The entity number.
        var id: Int

        /// The index into the frame's model list; 0 is no model.
        var model: Int

        /// The model's animation frame.
        var frame: Int

        /// The index of the skin the model is drawn with.
        var skin: Int

        /// The entity's position as x, y, z in world units.
        var origin: [Float]

        /// The entity's pitch, yaw and roll in degrees.
        var angles: [Float]

        /// Creates a record from an entity's pose.
        ///
        /// - Parameter pose: The pose to copy; its vectors are flattened to three-element arrays.
        init(_ pose: EntityPose) {
            id = pose.id
            model = pose.model
            frame = pose.frame
            skin = pose.skin
            origin = [pose.origin.x, pose.origin.y, pose.origin.z]
            angles = [pose.angles.x, pose.angles.y, pose.angles.z]
        }
    }

    /// One live particle.
    ///
    /// The checkpoint's ``particles`` holds one for each particle in the frame, in the frame's order.
    ///
    /// ```swift
    /// let record = ReplayCheckpoint.ParticleRecord(color: 15, origin: [128, 64, 24])
    /// ```
    struct ParticleRecord: Encodable {
        /// The particle's palette index.
        var color: Int

        /// The particle's position as x, y, z in world units.
        var origin: [Float]
    }

    /// The client's frame number when the checkpoint was taken.
    var number: Int

    /// The file name of the level's map, as the frame's world records it.
    var map: String

    /// The client's sign-on stage (``GameClient/signOn``).
    var signOn: Int

    /// The client's clock in seconds (``GameClient/time``).
    var time: Double

    /// The time stamp of the latest server message, in seconds (``GameClient/serverTime``).
    var serverTime: Double

    /// The time stamp of the server message before the latest (``GameClient/previousServerTime``).
    var previousServerTime: Double

    /// How far between the last two server messages the entities were placed, 0 to 1.
    var fraction: Float

    /// The view the frame is drawn from.
    var camera: CameraRecord

    /// The names of the level's models, in the order the server sent them.
    var modelNames: [String]

    /// The poses of the entities drawn this frame.
    var entities: [PoseRecord]

    /// The pose of the weapon in front of the camera, or `nil` when there is none.
    var weapon: PoseRecord?

    /// The entity number the player views the level through (``GameClient/viewEntity``).
    var viewEntity: Int

    /// The raw bit flags of the items the player carries.
    var items: UInt32

    /// The values of the player's statistics, such as health and ammunition, as the HUD reads them.
    var stats: [Int]

    /// The pattern string of each light style (``GameClient/lightStyles``).
    var lightStyles: [String]

    /// The frame's 256 RGB triples as 768 bytes, with the damage, bonus and powerup tints applied.
    var palette: [UInt8]

    /// The state of the client's random number generator.
    var randomState: UInt32

    /// The live particles in their positions this frame.
    var particles: [ParticleRecord]

    /// Creates a checkpoint from a finished frame and the client that made it.
    ///
    /// - Parameters:
    ///   - frame: The frame to record: its camera, entities, HUD, palette and particles.
    ///   - client: The client whose clocks, sign-on stage, light styles and random state to record.
    init(frame: RenderFrame, client: GameClient) {
        number = frame.number
        map = frame.world.map.file
        signOn = client.signOn
        time = client.time
        serverTime = client.serverTime
        previousServerTime = client.previousServerTime
        fraction = frame.interpolationFraction
        let camera = frame.camera
        self.camera = CameraRecord(
            origin: [camera.origin.x, camera.origin.y, camera.origin.z],
            angles: [camera.angles.x, camera.angles.y, camera.angles.z], fieldOfViewX: camera.fieldOfView.x)
        modelNames = frame.world.modelNames
        entities = frame.entities.map(PoseRecord.init)
        weapon = frame.viewWeapon.map(PoseRecord.init)
        viewEntity = client.viewEntity
        items = frame.hud.items.rawValue
        stats = frame.hud.stats.values
        lightStyles = client.lightStyles
        palette = frame.palette
        randomState = client.random.state
        particles = frame.particles.map {
            ParticleRecord(color: $0.color, origin: [$0.origin.x, $0.origin.y, $0.origin.z])
        }
    }

    /// Returns the checkpoint as JSON with its keys in sorted order.
    ///
    /// - Returns: The UTF-8 bytes of the JSON object.
    /// - Throws: An `EncodingError` if a value can't be encoded, such as a non-finite number.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
}
