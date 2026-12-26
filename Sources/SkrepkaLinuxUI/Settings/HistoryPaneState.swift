import Foundation
import SkrepkaIPC
import SkrepkaRules

/// The History pane, as the widgets draw it: the three figures, the two
/// retention choices and Clear….
public struct HistoryPaneState: Sendable, Hashable {
    /// One drop-down: its labels, which is chosen, and the value behind each.
    public struct Choice: Sendable, Hashable {
        public let labels: [String]
        public let values: [Int]
        public let selected: Int

        /// Nothing to offer yet: the daemon has not said what the limit is, and
        /// guessing "Unlimited" would misstate it.
        static let unknown = Choice(labels: ["—"], values: [], selected: 0)
    }

    public let banner: SyncPaneState.Banner?
    /// Entries, pinned and images, as text — "—" until the daemon has
    /// answered, and when it could not read the history.
    public let entries: String
    public let pinned: String
    public let images: String
    public let keepAtMost: Choice
    public let discardAfter: Choice
    public let isEditable: Bool
    public let isClearEnabled: Bool
    public let clearTitle: String

    /// Works out what the pane draws.
    ///
    /// - Parameter model: The settings as the window knows them.
    public init(_ model: PreferencesModel) {
        let document = model.document
        let history = document?.history.problem == nil ? document?.history : nil
        let retention = document?.retention
        banner = PreferencesBanner.banner(model)
        entries = Self.count(history?.entries)
        pinned = Self.count(history?.pinned)
        images = Self.count(history?.images)
        let items = model.inFlight.last { $0.maximumItems != nil }?.maximumItems ?? retention?.maximumItems
        let days =
            model.inFlight.last { $0.maximumAgeDays != nil }?.maximumAgeDays ?? retention?.maximumAgeDays
        keepAtMost = items.map { Choice(.items, current: $0) } ?? .unknown
        discardAfter = days.map { Choice(.ageDays, current: $0) } ?? .unknown
        isEditable = model.isEditable
        isClearEnabled = model.isEditable && !model.isClearing
        clearTitle = model.isClearing ? "Clearing…" : "Clear…"
    }

    private static func count(_ value: Int?) -> String {
        guard let value else { return "—" }
        return value.formatted()
    }
}

extension HistoryPaneState.Choice {
    init(_ limit: SettingLimit, current: Int) {
        let values = limit.choices(including: current)
        self.init(
            labels: values.map(limit.label(for:)),
            values: values,
            selected: values.firstIndex(of: current) ?? 0
        )
    }
}
