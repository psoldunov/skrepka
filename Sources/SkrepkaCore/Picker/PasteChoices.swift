/// The entries the user picked to paste, and which of them may still write the
/// clipboard.
///
/// Writing the files a peer sent can take seconds. By then the user may have
/// picked another entry or copied something, and either is newer than the paste.
public struct PasteChoices: Sendable {
    /// One pick.
    public struct Choice: Sendable {
        fileprivate let number: Int
        fileprivate let changeCount: Int
    }

    private var latest = 0

    public init() {}

    /// Records a pick, which outdates every earlier one.
    ///
    /// - Parameter changeCount: the clipboard's change count as it was made.
    public mutating func choose(changeCount: Int) -> Choice {
        latest += 1
        return Choice(number: latest, changeCount: changeCount)
    }

    /// Whether the user has picked nothing since.
    public func isLatest(_ choice: Choice) -> Bool { choice.number == latest }

    /// Whether the choice is the latest and nobody has written the clipboard
    /// since. Ask right before clearing it.
    public func mayWrite(_ choice: Choice, currentChangeCount: Int) -> Bool {
        isLatest(choice) && choice.changeCount == currentChangeCount
    }
}
