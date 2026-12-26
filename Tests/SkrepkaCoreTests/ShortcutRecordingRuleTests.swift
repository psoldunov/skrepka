import SkrepkaCore
import Testing

@Suite("Shortcut recording rule")
struct ShortcutRecordingRuleTests {
    @Test("A key that types something is refused without ⌘, ⌥ or ⌃")
    func bareKeyIsRefused() {
        #expect(!accepts())
    }

    @Test("A function key is a shortcut on its own")
    func functionKeyNeedsNoModifier() {
        #expect(accepts(isFunctionKey: true))
    }

    @Test("Any one of ⌘, ⌥ and ⌃ is enough")
    func oneModifierIsEnough() {
        #expect(accepts(isCommandHeld: true))
        #expect(accepts(isOptionHeld: true))
        #expect(accepts(isControlHeld: true))
    }

    /// Asks the rule about one key press, with everything not named left off.
    ///
    /// - Parameters:
    ///   - isFunctionKey: the key is a function key.
    ///   - isCommandHeld: ⌘ was down.
    ///   - isOptionHeld: ⌥ was down.
    ///   - isControlHeld: ⌃ was down.
    /// - Returns: the rule's answer.
    private func accepts(
        isFunctionKey: Bool = false,
        isCommandHeld: Bool = false,
        isOptionHeld: Bool = false,
        isControlHeld: Bool = false
    ) -> Bool {
        ShortcutRecordingRule.accepts(
            isFunctionKey: isFunctionKey,
            isCommandHeld: isCommandHeld,
            isOptionHeld: isOptionHeld,
            isControlHeld: isControlHeld
        )
    }
}
