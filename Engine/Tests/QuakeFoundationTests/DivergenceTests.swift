// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeFoundation
import Testing

@Suite("Divergence ledger")
struct DivergenceTests {
    /// The repository root, three folders above this file (`Engine/Tests/QuakeFoundationTests`).
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../..").standardizedFileURL

    static func ledger() throws -> String {
        try String(contentsOf: root.appendingPathComponent("Docs/divergence-ledger.md"), encoding: .utf8)
    }

    static func revertPatches() throws -> [String: String] {
        let folder = root.appendingPathComponent("Reference/vkquake/ledger")
        var patches: [String: String] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name.hasSuffix(".patch") {
            patches[String(name.prefix(3))] = try String(
                contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
        }
        return patches
    }

    @Test("Classic follows WinQuake everywhere; extended follows vkQuake only where a mod needs it (D-28)")
    func profilesFollowTheOwnersRuling() {
        let modRelevant: Set<String> = [
            "L02", "L03", "L04", "L05", "L06", "L09", "L10", "L11", "L13", "L14", "L16", "L20",
        ]
        for divergence in Divergence.allCases {
            #expect(!EngineProfile.classic.follows(divergence), "\(divergence)")
            #expect(divergence.affectsModsRunning == modRelevant.contains(divergence.ledgerID), "\(divergence)")
            #expect(EngineProfile.extended.follows(divergence) == divergence.affectsModsRunning, "\(divergence)")
            if !divergence.affectsModsRunning {
                #expect(divergence.value(in: .classic) == divergence.value(in: .extended), "\(divergence)")
            }
        }
    }

    @Test("The extended oracle reverts exactly the entries extended keeps from WinQuake")
    func extendedOracleMatchesRuling() throws {
        let script = try String(
            contentsOf: Self.root.appendingPathComponent("Reference/vkquake/build.py"), encoding: .utf8)
        let line = try #require(script.split(separator: "\n").first { $0.hasPrefix("KEPT_WINQUAKE = (") })
        let kept = Set(line.split(separator: "'").filter { $0.hasPrefix("L") }.map(String.init))
        #expect(kept == Set(Divergence.allCases.filter { !$0.affectsModsRunning }.map(\.ledgerID)))
    }

    @Test("Every case names both C source locations")
    func casesNameBothSources() {
        for divergence in Divergence.allCases {
            #expect(divergence.winQuakeSource.hasPrefix("WinQuake/"), "\(divergence)")
            #expect(divergence.vkQuakeSource.hasPrefix("vkQuake/Quake/"), "\(divergence)")
            #expect(divergence.winQuakeSource.contains(".c "), "\(divergence)")
        }
    }

    @Test("The ledger document lists exactly the Divergence cases, with both sources each")
    func documentMatchesCases() throws {
        let text = try Self.ledger()
        let documented = Set(
            text.split(separator: "\n").filter { $0.hasPrefix("### L") }.map { String($0.dropFirst(4).prefix(3)) })
        #expect(documented == Set(Divergence.allCases.map(\.ledgerID)))
        for divergence in Divergence.allCases {
            #expect(text.contains("- WinQuake: `\(divergence.winQuakeSource)`"), "\(divergence.ledgerID)")
            #expect(text.contains("- vkQuake: `\(divergence.vkQuakeSource)`"), "\(divergence.ledgerID)")
            #expect(text.contains("`\(divergence)`"), "\(divergence.ledgerID) names its Swift case")
        }
    }

    @Test("Every entry has one revert patch that cites it, and no patch is unlisted")
    func revertPatchesMatchCases() throws {
        let patches = try Self.revertPatches()
        #expect(Set(patches.keys) == Set(Divergence.allCases.map(\.ledgerID)))
        for (id, text) in patches {
            #expect(text.hasPrefix("SPDX-License-Identifier: GPL-2.0-or-later\n"), "\(id)")
            #expect(text.contains("ledger \(id)"), "\(id) cites its entry")
        }
    }

    @Test("L15: sv_aim stays 0.93 in both profiles")
    func autoaimKept() {
        #expect(Divergence.autoaim.value(in: .classic) == .number(0.93))
        #expect(Divergence.autoaim.value(in: .extended) == .number(0.93))
    }
}
