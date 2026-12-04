/// Whether an automatic paste is still safe to send, asked after activation and
/// right before the keystroke.
public enum PasteTargetCheck {
    /// Compares what is true now with what the paste was prepared for.
    ///
    /// - Parameters:
    ///   - isTargetFrontmost: whether the intended app will receive key events.
    ///   - writtenChangeCount: the pasteboard's change count after our write.
    ///   - currentChangeCount: the pasteboard's change count now.
    /// - Returns: why the paste must be skipped, worded for the user, or nil
    ///   when it is safe to send.
    public static func skipReason(
        isTargetFrontmost: Bool,
        writtenChangeCount: Int,
        currentChangeCount: Int
    ) -> String? {
        guard writtenChangeCount == currentChangeCount else {
            return "The clipboard changed before the paste, so nothing was pasted."
        }
        guard isTargetFrontmost else {
            return "Another app came to the front, so nothing was pasted. The entry is on the clipboard."
        }
        return nil
    }
}
