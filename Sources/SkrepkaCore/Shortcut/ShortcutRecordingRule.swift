/// Which key presses the shortcut recorder may store as a global shortcut.
///
/// A global shortcut takes its key away from every other app. A letter, Tab,
/// Space or Return on its own would stop working everywhere, and Shift does not
/// help: ⇧A is how people type a capital. A function key types nothing, so it is
/// an ordinary shortcut on its own.
public enum ShortcutRecordingRule {
    /// Whether a key press is safe to take from every other app.
    ///
    /// Shift, Caps Lock and Fn are not asked for, because none of them makes a
    /// key safe to take.
    ///
    /// - Parameters:
    ///   - isFunctionKey: the key is one of F1 to F20.
    ///   - isCommandHeld: ⌘ was down.
    ///   - isOptionHeld: ⌥ was down.
    ///   - isControlHeld: ⌃ was down.
    /// - Returns: true for a function key, and for any key held with ⌘, ⌥ or ⌃.
    public static func accepts(
        isFunctionKey: Bool,
        isCommandHeld: Bool,
        isOptionHeld: Bool,
        isControlHeld: Bool
    ) -> Bool {
        isFunctionKey || isCommandHeld || isOptionHeld || isControlHeld
    }
}
