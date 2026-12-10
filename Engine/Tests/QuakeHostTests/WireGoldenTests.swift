// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeNetworking
import QuakeTestSupport
import Testing

@testable import QuakeHost

/// 2.0 chunk 11.3: the wire golden pinned at the v2 branch point by `Scripts/wire-golden.sh --pin`. The demos and
/// the encounter are checked here; `CampaignTests` checks every campaign level's line in the same run as its table.
@Suite("Wire golden", .tags(.retailData, .parity))
struct WireGoldenTests {
    /// Name to line, from `Fixtures/wire-golden.tsv`.
    static let lines: [String: String] = {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/wire-golden.tsv")
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let rows = text.split(separator: "\n").filter { !$0.hasPrefix("#") }.map(String.init)
        return Dictionary(rows.map { (String($0.prefix { $0 != "\t" }), $0) }, uniquingKeysWith: { first, _ in first })
    }()

    @Test("The golden covers the three demos, the encounter and all 73 campaign levels")
    func coversEverything() {
        #expect(Self.lines.count == 77)
        #expect(Self.lines.keys.filter { $0.hasPrefix("campaign/") }.count == 73)
        #expect(["demo/demo1", "demo/demo2", "demo/demo3", "encounter/e1m1"].allSatisfy { Self.lines[$0] != nil })
    }

    @Test(
        "Each retail demo parses exactly as at the branch point", .enabled(if: RetailData.isAvailable),
        arguments: ["demo1", "demo2", "demo3"])
    func demoParse(demo: String) throws {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        #expect(try WireGolden.demoLine(assets: assets, demo: demo) == Self.lines["demo/\(demo)"])
    }

    @Test("The e1m1 encounter sends exactly the branch point's datagrams", .enabled(if: RetailData.isAvailable))
    func encounterDatagrams() throws {
        let assets = try GameAssets(directory: try #require(RetailData.directory))
        let datagrams = try ScriptedPlay.encounterDatagrams(assets: assets)
        #expect(WireGolden.line(name: "encounter/e1m1", datagrams: datagrams) == Self.lines["encounter/e1m1"])
    }

    @Test("One changed byte, or a reliable message sent unreliably, changes the digest")
    func digestIsSensitive() {
        let message = ChannelMessage(isReliable: true, bytes: [1, 2, 3])
        let base = WireGolden.line(name: "x", datagrams: [message])
        #expect(base == WireGolden.line(name: "x", datagrams: [message]))
        #expect(base != WireGolden.line(name: "x", datagrams: [ChannelMessage(isReliable: true, bytes: [1, 2, 4])]))
        #expect(base != WireGolden.line(name: "x", datagrams: [ChannelMessage(isReliable: false, bytes: [1, 2, 3])]))
        let split = [ChannelMessage(isReliable: true, bytes: [1]), ChannelMessage(isReliable: true, bytes: [2, 3])]
        #expect(!WireGolden.line(name: "x", datagrams: split).hasSuffix(String(base.suffix(64))))
    }
}
