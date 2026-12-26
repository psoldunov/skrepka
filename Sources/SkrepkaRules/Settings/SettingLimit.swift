import Foundation

/// A limit the user picks in Settings or with `skrepka config`: its default,
/// what is offered, what is accepted and what it is called.
///
/// Zero is a choice, not an absence: "no limit" for history, "never" for
/// ``fileBytes``.
public enum SettingLimit: Sendable {
    /// The most unpinned entries kept.
    case items
    /// The oldest an unpinned entry may get.
    case ageDays
    /// The largest copy of files whose contents sync.
    case fileBytes

    private static let megabyte = 1024 * 1024

    public var defaultValue: Int {
        switch self {
        case .items: 500
        case .ageDays: 30
        case .fileBytes: maximum
        }
    }

    /// The largest value accepted. For files it is the protocol's payload
    /// ceiling, `SyncLimits.maximumPayloadBytes`; a test holds the two together.
    public var maximum: Int {
        switch self {
        case .items: 1_000_000
        case .ageDays: 36_500
        case .fileBytes: 32 * Self.megabyte
        }
    }

    /// What a pane offers, in order, with `current` slotted in when it is not
    /// among them: a menu that cannot show the value in force would silently
    /// offer to change it.
    public func choices(including current: Int) -> [Int] {
        let offered =
            switch self {
            case .items: [100, 250, 500, 1000, 5000]
            case .ageDays: [1, 7, 30, 90, 365]
            case .fileBytes: [1, 5, 10, 20, 32].map { $0 * Self.megabyte }
            }
        let limits = Set(offered + [current]).filter { $0 > 0 }.sorted()
        return self == .fileBytes ? [0] + limits : limits + [0]
    }

    /// What `value` is called on screen. A file size that is not whole
    /// megabytes keeps a decimal, so it never reads as a choice it is not.
    ///
    /// - Parameter value: The limit, in this setting's own unit.
    /// - Returns: The label.
    public func label(for value: Int) -> String {
        switch self {
        case .items: value == 0 ? "Unlimited" : "\(value) item\(value == 1 ? "" : "s")"
        case .ageDays:
            switch value {
            case 0: "Never"
            case 1: "1 day"
            case 365: "1 year"
            default: "\(value) days"
            }
        case .fileBytes where value == 0: "Off"
        case .fileBytes:
            value.isMultiple(of: Self.megabyte)
                ? "\(value / Self.megabyte) MB"
                : String(format: "%.1f MB", Double(value) / Double(Self.megabyte))
        }
    }

    /// Why `value` cannot be set, or nil when it can.
    public func refusal(of value: Int) -> String? {
        let (name, zero) =
            switch self {
            case .items: ("item", "for no limit")
            case .ageDays: ("age", "for no limit")
            case .fileBytes: ("file size", "to stop syncing file contents")
            }
        if value < 0 { return "the \(name) limit cannot be negative — use 0 \(zero)" }
        guard value > maximum else { return nil }
        let most = self == .fileBytes ? label(for: maximum) : "\(maximum)"
        return "the \(name) limit can be at most \(most) — use 0 \(zero)"
    }
}
