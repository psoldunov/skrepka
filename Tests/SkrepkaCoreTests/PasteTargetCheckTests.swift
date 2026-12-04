import SkrepkaCore
import Testing

@Suite("Paste target check")
struct PasteTargetCheckTests {
    @Test("sends when the target is frontmost and the pasteboard is ours")
    func safeToPaste() {
        #expect(
            PasteTargetCheck.skipReason(isTargetFrontmost: true, writtenChangeCount: 7, currentChangeCount: 7)
                == nil)
    }

    @Test("skips when another app is frontmost")
    func otherAppInFront() {
        #expect(
            PasteTargetCheck.skipReason(
                isTargetFrontmost: false, writtenChangeCount: 7, currentChangeCount: 7) != nil)
    }

    @Test("skips when the pasteboard changed after our write", arguments: [true, false])
    func pasteboardChanged(isTargetFrontmost: Bool) {
        let reason = PasteTargetCheck.skipReason(
            isTargetFrontmost: isTargetFrontmost, writtenChangeCount: 7, currentChangeCount: 8)
        #expect(reason?.contains("clipboard changed") == true)
    }
}
