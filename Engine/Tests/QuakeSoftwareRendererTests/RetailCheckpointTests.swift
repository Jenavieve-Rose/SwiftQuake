// SPDX-License-Identifier: GPL-2.0-or-later
import CryptoKit
import Foundation
import QuakeAssets
import QuakeClient
import QuakeHost
import QuakeSoftwareRenderer
import QuakeTestSupport
import Testing

/// The finished screens of the retail demos at the checkpoint frames, status bar and console included.
///
/// The expected values are SHA-256 digests of the screens WinQuake itself drew (`Reference/capture.c`'s
/// software mode, `demo-NNN.idx`), so equal digests mean 0 differing indices without committing game pixels.
/// `Reference/verify_software.py` makes the same comparison stage by stage against a fresh C run.
@Suite(
    "Retail demo checkpoints", .tags(.retailData, .parity), .enabled(if: RetailData.isAvailable, "needs Game Files/id1")
)
struct RetailCheckpointTests {
    static let referenceDigests: [String: [Int: String]] = [
        "demo1": [
            32: "e3cfe788cfd6c9c41de130810333175e8cd1dce8eb3f6d2e1df2475a108aeb03",
            128: "e2d9a82303e7c8ec9d29151ad186b02d38f7f0cdb8dfc2a5d3f4bcc14eeb72e6",
            256: "f5aa0a20f0f8c7a184bc52cb1b997e03aa2846f2e9d0a5e51ca4611bf4ea2731",
        ],
        "demo2": [
            32: "eb951fca63a6bcac645ea90e53def92666a3dd11664ff71336b3c670c1d8460d",
            128: "18c6560e29eb2ae44970867b323fdd1285b755fd7414b44f294e260e8036f8c6",
            256: "3e5b013d94c93d310c17780761d27ccd2156ef5f3eec95918bebf712b86d4555",
        ],
        "demo3": [
            32: "59199e3f22ed06b5841f00f6119c16cdb47b21fbb2bf071bd14581255608aded",
            128: "20a420d624211eb2fd1291fb0ecb7c7f6f794ae26cbfafb3670294262d49ba76",
            256: "de92761659716ae4c8fc904a5927bb5d59ce860cc9791c804cddfb3d0cef968c",
        ],
    ]

    @Test("Screens at frames 32, 128 and 256 match WinQuake's", arguments: ["demo1", "demo2", "demo3"])
    func checkpoints(demo: String) throws {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        var player = try DemoPlayer(assets: assets, demoNamed: demo)
        let renderer = try SoftwareRenderer(assets: assets)
        renderer.settings.notifyTime = 0
        let expected = try #require(Self.referenceDigests[demo])
        let last = try #require(expected.keys.max())
        var clock = HostClock()
        var digests: [Int: String] = [:]
        while player.ending == nil && digests.count < expected.count {
            _ = clock.advance(by: 1 / 60)
            guard let frame = try player.advance(delta: clock.frameDuration, observer: nil) else { continue }
            renderer.render(frame)
            if expected[frame.number] != nil {
                digests[frame.number] = SHA256.hash(data: Data(renderer.framebuffer.pixels))
                    .map { String(format: "%02x", $0) }.joined()
            }
            if frame.number >= last { break }
        }
        #expect(digests == expected)
    }
}
