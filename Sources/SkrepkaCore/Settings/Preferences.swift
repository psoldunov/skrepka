import Foundation
import Observation
import SkrepkaRules
import SkrepkaSync

/// User-visible settings, backed by `UserDefaults`.
///
/// Observation-based so SwiftUI tracks reads in `body` directly; writes go
/// straight through to defaults, which is what makes them survive a relaunch.
@MainActor
@Observable
public final class Preferences {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        maximumItems = max(0, defaults.value(for: .maximumItems))
        maximumAgeDays = max(0, defaults.value(for: .maximumAgeDays))
        excludedBundleIDs = Set(defaults.value(for: .excludedBundleIDs))
        pasteAutomatically = defaults.value(for: .pasteAutomatically)
        hasCompletedFirstRun = defaults.value(for: .hasCompletedFirstRun)
        syncEnabled = defaults.value(for: .syncEnabled)
        maximumFileSyncBytes = FileSyncLimit.clamped(defaults.value(for: .maximumFileSyncBytes))
        hasRemovedUniversalClipboardRelays = defaults.value(for: .hasRemovedUniversalClipboardRelays)
    }

    /// ``SettingLimit/items``. 0, "no limit", is stored rather than the key
    /// removed, which would read back as the default and undo the choice.
    public var maximumItems: Int {
        didSet { defaults.set(maximumItems, for: .maximumItems) }
    }

    /// ``SettingLimit/ageDays``; 0 for no limit.
    public var maximumAgeDays: Int {
        didSet { defaults.set(maximumAgeDays, for: .maximumAgeDays) }
    }

    /// Apps whose copies are never recorded. Backstop for password managers
    /// that do not set the `org.nspasteboard.*` markers.
    public var excludedBundleIDs: Set<String> {
        didSet { defaults.set(Array(excludedBundleIDs).sorted(), for: .excludedBundleIDs) }
    }

    // Launch at login is deliberately absent. launchd owns that answer, and it
    // changes without Skrepka running — in System Settings, or when the app is
    // moved out of `/Applications`. A copy here would be a second source of
    // truth that goes stale on disk and cannot be refreshed while the app is
    // not running, so the switch reads `SMAppService` directly. See
    // `LoginItem.state` and `GeneralSettingsView`.

    /// When off, selecting an entry only puts it on the pasteboard and the user
    /// pastes themselves — which needs no Accessibility permission.
    public var pasteAutomatically: Bool {
        didSet { defaults.set(pasteAutomatically, for: .pasteAutomatically) }
    }

    /// Set once the welcome window has been shown, so it never reappears.
    public var hasCompletedFirstRun: Bool {
        didSet { defaults.set(hasCompletedFirstRun, for: .hasCompletedFirstRun) }
    }

    /// Whether history is shared with paired devices on the local network.
    ///
    /// Off by default, and deliberately not a thing an upgrade switches on:
    /// turning it on opens a listening socket and publishes this machine on the
    /// local network, which is not something to start doing to somebody who
    /// installed a clipboard manager.
    public var syncEnabled: Bool {
        didSet { defaults.set(syncEnabled, for: .syncEnabled) }
    }

    /// The largest copy of files whose contents sync, in bytes; 0 when file
    /// contents never sync. See `SkrepkaSync.FileSyncLimit` for where it is
    /// applied — at capture, when offering history, and when fetching it.
    ///
    /// Clamped on the way in, so a hand-edited defaults domain cannot hand
    /// sync a negative limit or one past the protocol's ceiling.
    public var maximumFileSyncBytes: Int {
        didSet {
            // Assigning inside `didSet` stores without calling it again, so
            // the clamped value is written here rather than on a second pass.
            let clamped = FileSyncLimit.clamped(maximumFileSyncBytes)
            if clamped != maximumFileSyncBytes { maximumFileSyncBytes = clamped }
            defaults.set(clamped, for: .maximumFileSyncBytes)
        }
    }

    /// Set once history has been cleared of the Universal Clipboard relays
    /// earlier builds recorded — see `HistoryStore.removeUniversalClipboardRelays()`.
    ///
    /// Not a setting: the user never sees it. It is here because it has to
    /// survive a relaunch, like ``hasCompletedFirstRun``, and the clean-up is too
    /// costly to repeat on every one.
    public var hasRemovedUniversalClipboardRelays: Bool {
        didSet {
            defaults.set(hasRemovedUniversalClipboardRelays, for: .hasRemovedUniversalClipboardRelays)
        }
    }

    public var retentionPolicy: RetentionPolicy {
        RetentionPolicy(maximumItems: maximumItems, maximumAgeDays: maximumAgeDays)
    }

    public var captureRules: CaptureRules {
        CaptureRules(excludedBundleIDs: excludedBundleIDs)
    }
}

/// A typed defaults key and the value to use when nothing is stored.
///
/// Carrying the default here means a typo is a compile error rather than a
/// setting that silently never persists, and no call site repeats `?? default`.
struct PreferenceKey<Value: Sendable>: Sendable {
    let name: String
    let defaultValue: Value

    static var maximumItems: PreferenceKey<Int> {
        .init(name: "maximumItems", defaultValue: SettingLimit.items.defaultValue)
    }
    static var maximumAgeDays: PreferenceKey<Int> {
        .init(name: "maximumAgeDays", defaultValue: SettingLimit.ageDays.defaultValue)
    }
    static var excludedBundleIDs: PreferenceKey<[String]> {
        .init(name: "excludedBundleIDs", defaultValue: [])
    }
    static var pasteAutomatically: PreferenceKey<Bool> {
        .init(name: "pasteAutomatically", defaultValue: true)
    }
    static var hasCompletedFirstRun: PreferenceKey<Bool> {
        .init(name: "hasCompletedFirstRun", defaultValue: false)
    }
    static var syncEnabled: PreferenceKey<Bool> {
        .init(name: "syncEnabled", defaultValue: false)
    }
    static var maximumFileSyncBytes: PreferenceKey<Int> {
        .init(name: "maximumFileSyncBytes", defaultValue: SettingLimit.fileBytes.defaultValue)
    }
    static var hasRemovedUniversalClipboardRelays: PreferenceKey<Bool> {
        .init(name: "hasRemovedUniversalClipboardRelays", defaultValue: false)
    }
}

extension UserDefaults {
    func value<Value>(for key: PreferenceKey<Value>) -> Value {
        object(forKey: key.name) as? Value ?? key.defaultValue
    }

    func set<Value>(_ value: Value, for key: PreferenceKey<Value>) {
        set(value, forKey: key.name)
    }
}
