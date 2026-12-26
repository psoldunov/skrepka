import AppKit
import KeyboardShortcuts
import SkrepkaCore

/// Adapts a `KeyboardShortcuts.Shortcut` to ``ShortcutSymbols``.
///
/// Deliberately not `Shortcut.description`: that reaches `"space_key".localized`
/// and so `Bundle.module`, which traps on any machine without this
/// repository's `.build` directory — the crash that took Settings down.
enum ShortcutFormatter {
    /// Writes a shortcut the way macOS does, such as ⌃⌥⇧⌘V.
    ///
    /// The key's character comes from the library, which resolves it through the
    /// current keyboard layout without touching its resources. That lookup traps
    /// on a key code over 16 bits, which a damaged preferences file can hold, so
    /// such a key is not looked up and shows as unknown.
    /// - Parameter shortcut: The shortcut to write.
    /// - Returns: Its modifiers and key.
    static func string(for shortcut: KeyboardShortcuts.Shortcut) -> String {
        ShortcutSymbols.string(
            carbonKeyCode: shortcut.carbonKeyCode,
            modifiers: shortcut.modifiers,
            character: UInt16(exactly: shortcut.carbonKeyCode) == nil
                ? nil : shortcut.nsMenuItemKeyEquivalent
        )
    }
}
