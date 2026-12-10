// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeTestSupport
import Testing

@Suite("Mod data")
struct ModDataTests {
    @Test("Each mod pins at least its first pack")
    func everyModIsPinned() {
        for mod in ModData.Mod.allCases {
            let digests = ModData.expectedDigests[mod] ?? [:]
            #expect(digests["pak0.pak"] != nil, "\(mod)")
            #expect(digests.values.allSatisfy { $0.count == 64 }, "\(mod)")
        }
    }

    @Test("A skipped mod test says which mod and why")
    func skipReasonNamesTheMod() {
        for mod in ModData.Mod.allCases {
            let reason = ModData.skipReason(mod).rawValue
            #expect(reason.hasPrefix("needs \(mod.rawValue) beside id1: "))
            #expect(ModData.isAvailable(mod) == (ModData.problem(mod) == nil))
        }
    }
}
