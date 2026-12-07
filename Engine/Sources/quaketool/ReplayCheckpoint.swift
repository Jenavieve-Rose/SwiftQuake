// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeClient
import QuakeFoundation

/// The client state the C reference prints at a checkpoint frame, as JSON for `verify_replay.py`.
struct ReplayCheckpoint: Encodable {
    struct CameraRecord: Encodable {
        var origin: [Float]
        var angles: [Float]
        var fieldOfViewX: Float
    }

    struct PoseRecord: Encodable {
        var id: Int
        var model: Int
        var frame: Int
        var skin: Int
        var origin: [Float]
        var angles: [Float]

        init(_ pose: EntityPose) {
            id = pose.id
            model = pose.model
            frame = pose.frame
            skin = pose.skin
            origin = [pose.origin.x, pose.origin.y, pose.origin.z]
            angles = [pose.angles.x, pose.angles.y, pose.angles.z]
        }
    }

    struct ParticleRecord: Encodable {
        var color: Int
        var origin: [Float]
    }

    var number: Int
    var map: String
    var signOn: Int
    var time: Double
    var serverTime: Double
    var previousServerTime: Double
    var fraction: Float
    var camera: CameraRecord
    var modelNames: [String]
    var entities: [PoseRecord]
    var weapon: PoseRecord?
    var viewEntity: Int
    var items: UInt32
    var stats: [Int]
    var lightStyles: [String]
    var palette: [UInt8]
    var randomState: UInt32
    var particles: [ParticleRecord]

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

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
}
