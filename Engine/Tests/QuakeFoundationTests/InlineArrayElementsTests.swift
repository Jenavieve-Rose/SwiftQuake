// SPDX-License-Identifier: GPL-2.0-or-later
import QuakeFoundation
import Testing

@Suite("InlineArray helpers")
struct InlineArrayElementsTests {
    @Test("Elements, equality and searches follow index order")
    func helpers() {
        let styles: [4 of UInt8] = [0, 10, 255, 3]
        #expect(styles.elements == [0, 10, 255, 3])
        #expect(styles.elementsEqual([0, 10, 255, 3]))
        #expect(!styles.elementsEqual([0, 10, 255, 4]))
        #expect(styles.firstIndex { $0 == 255 } == 2)
        #expect(styles.firstIndex { $0 == 7 } == nil)
        #expect(styles.allSatisfy { $0 <= 255 })
        #expect(!styles.allSatisfy { $0 < 64 })
    }
}
