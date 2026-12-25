import Foundation
import SkrepkaRules

/// A change to some of the daemon's settings: what
/// ``SkrepkaInterface/Member/setSettings`` takes. Since interface version 4.
///
/// Every field is optional and nil leaves that setting alone, so a client
/// changes one thing without reading and re-sending the rest — two windows
/// flipping different switches cannot undo each other — and a setting added
/// later needs a field here rather than a new member.
///
/// Limits use 0 for "no limit", as ``SettingsDocument`` does. The daemon
/// answers one it will not take with an `ok: false` ``ActionDocument`` carrying
/// ``refusal``.
public struct SettingsPatch: SkrepkaDocument, Hashable {
    public let version: UInt32
    public var maximumItems: Int?
    public var maximumAgeDays: Int?
    // swiftlint:disable:next discouraged_optional_boolean
    public var syncEnabled: Bool?  // Three states on purpose: nil leaves sync alone.
    /// ``SettingsDocument/FileSync/maximumBytes``. Since version 5.
    public var maximumFileSyncBytes: Int?
    /// ``SettingsDocument/Paste/isAutomatic``; nil leaves it alone. Since version 5.
    public var pasteAutomatically: Bool?  // swiftlint:disable:this discouraged_optional_boolean

    public init(
        maximumItems: Int? = nil,
        maximumAgeDays: Int? = nil,
        // swiftlint:disable:next discouraged_optional_boolean
        syncEnabled: Bool? = nil,  // Nil means "no change", as for every field here.
        maximumFileSyncBytes: Int? = nil,
        // swiftlint:disable:next discouraged_optional_boolean
        pasteAutomatically: Bool? = nil,  // Nil means "no change".
        version: UInt32 = SkrepkaInterface.version
    ) {
        self.version = version
        self.maximumItems = maximumItems
        self.maximumAgeDays = maximumAgeDays
        self.syncEnabled = syncEnabled
        self.maximumFileSyncBytes = maximumFileSyncBytes
        self.pasteAutomatically = pasteAutomatically
    }

    /// Whether the patch changes nothing at all.
    public var isEmpty: Bool {
        maximumItems == nil && maximumAgeDays == nil && syncEnabled == nil
            && maximumFileSyncBytes == nil && pasteAutomatically == nil
    }

    /// Why the daemon would refuse this patch, or nil when every limit it names
    /// is in range. The CLI asks before it sends; the daemon is the authority.
    public var refusal: String? {
        maximumItems.flatMap(SettingLimit.items.refusal(of:))
            ?? maximumAgeDays.flatMap(SettingLimit.ageDays.refusal(of:))
            ?? maximumFileSyncBytes.flatMap(SettingLimit.fileBytes.refusal(of:))
    }
}
