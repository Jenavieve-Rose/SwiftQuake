// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeClient
import QuakeFoundation
import QuakeTestSupport

/// A throwaway game directory set up as `Reference/capture.c`'s room mode sets up WinQuake: the test palette
/// from `room.pal`, an identity colormap (every light level maps an index to itself), a `gfx.wad` holding a
/// blank `conchars`, the `room.bsp` fixture as `maps/qrefroom.bsp`, and a demo that only enters that map.
final class RendererFixture {
    static let fixtures = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures")
    static let colormapSize = 64 * 256
    static let characterSheetSize = 128 * 128

    let directory: URL
    let assets: GameAssets

    init() throws {
        let manager = FileManager.default
        directory = manager.temporaryDirectory.appending(path: "quakerenderer-\(UUID().uuidString)")
        for folder in ["gfx", "maps"] {
            try manager.createDirectory(at: directory.appending(path: folder), withIntermediateDirectories: true)
        }
        try Data(contentsOf: Self.fixtures.appending(path: "room.pal"))
            .write(to: directory.appending(path: "gfx/palette.lmp"))
        try Data((0..<Self.colormapSize).map { UInt8(truncatingIfNeeded: $0) })
            .write(to: directory.appending(path: "gfx/colormap.lmp"))
        try Self.characterWAD.write(to: directory.appending(path: "gfx.wad"))
        try manager.copyItem(
            at: Self.fixtures.appending(path: "room.bsp"), to: directory.appending(path: "maps/qrefroom.bsp"))
        try Self.roomDemo.write(to: directory.appending(path: "room.dem"))
        assets = try GameAssets(directory: directory)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// The first frame the room demo produces: the level, signed on, before any camera is placed.
    func firstFrame() throws -> RenderFrame? {
        var player = try DemoPlayer(assets: assets, demoNamed: "room")
        for _ in 0..<100 where player.ending == nil {
            if let frame = try player.advance(delta: Double(Float(1) / 60)) { return frame }
        }
        return nil
    }

    /// A WAD with one lump, `conchars`, stored as WinQuake's is: 128 by 128 raw pixels under the mip type.
    static var characterWAD: Data {
        var wad = ByteBuilder()
        wad.append(signature: "WAD2")
        wad.append(Int32(1))
        wad.append(Int32(12 + characterSheetSize))
        wad.append(bytes: repeatElement(UInt8(0), count: characterSheetSize))
        wad.append(Int32(12))
        wad.append(Int32(characterSheetSize))
        wad.append(Int32(characterSheetSize))
        wad.append(bytes: [WADLumpKind.mipTexture.rawValue, 0, 0, 0])
        wad.append("conchars", paddedTo: 16)
        return wad.data
    }

    /// One record: server info for `qrefroom`, sign-on stages 1 to 3, the time, and an entity update that
    /// completes the sign-on; then a second record so the client produces a frame.
    static var roomDemo: Data {
        var start = NetworkMessageWriter()
        start.write(ServerCommand.serverInfo.rawValue)
        start.write(Int32(15))
        start.write(UInt8(1))
        start.write(UInt8(0))
        for text in ["room", "maps/qrefroom.bsp", "", ""] { try? start.writeString(text) }
        for stage in UInt8(1)...3 {
            start.write(ServerCommand.signOnNumber.rawValue)
            start.write(stage)
        }
        start.write(ServerCommand.time.rawValue)
        start.writeFloat(1)
        var step = NetworkMessageWriter()
        step.write(ServerCommand.time.rawValue)
        step.writeFloat(1.1)
        var demo = ByteBuilder()
        demo.append(bytes: Array("-1\n".utf8))
        for record in [start.bytes + entityUpdate, step.bytes + entityUpdate] {
            demo.append(Int32(record.count))
            demo.append(SIMD3<Float>.zero)
            demo.append(bytes: record)
        }
        return demo.data
    }

    /// A compact update for entity 1 with the world model, which ends the sign-on.
    private static let entityUpdate: [UInt8] = [0x80 | 0x01, 0x04, 1, 1]
}
