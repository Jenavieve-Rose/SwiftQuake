// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeFoundation
import Testing

@testable import QuakeSoftwareRenderer

/// The scan pools keep WinQuake's sizes under the classic profile and grow under the extended one (2.0 Phase 12).
@Suite("Scan capacity")
struct ScanCapacityTests {
    @Test("classic keeps WinQuake's fixed pools")
    func classic() {
        let capacity = ScanCapacity(.classic)
        #expect(capacity == ScanCapacity())
        #expect(capacity.edges == 2400)
        #expect(capacity.surfaces == 800)
        #expect(capacity.brushVertices == 500)
        #expect(capacity.brushEdges == 1000)
        #expect(capacity.visibleEntities == 256)
        #expect(!capacity.grows)
        #expect(!capacity.closesSeams)
    }

    @Test("extended starts at the same sizes and grows")
    func extended() {
        let capacity = ScanCapacity(.extended)
        #expect(capacity.edges == 2400)
        #expect(capacity.surfaces == 800)
        #expect(capacity.grows)
        #expect(capacity.visibleEntities == .max)
        #expect(capacity.closesSeams)
    }
}
