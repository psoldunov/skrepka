import Foundation
import SkrepkaIPC

@testable import SkrepkaLinuxUI

/// A daemon for the General, History, Privacy and Diagnostics panes' calls:
/// it records each member called, claims whatever interface version the test
/// gives it, and applies a patch to the settings it answers.
actor FakePreferencesDaemon: SettingsDaemon {
    private(set) var calls: [String] = []
    private let version: UInt32
    private var document: SettingsDocument

    /// Makes a daemon holding the given settings.
    ///
    /// - Parameters:
    ///   - version: The interface version it claims.
    ///   - document: The settings it starts with.
    init(
        version: UInt32 = 4,
        document: SettingsDocument = PreferencesFixtures.settings()
    ) {
        self.version = version
        self.document = document
    }

    func interfaceVersion() async throws -> UInt32 {
        calls.append("interfaceVersion")
        return version
    }

    func settings() async throws -> SettingsDocument {
        calls.append("settings")
        return document
    }

    /// Records the call and applies the patch.
    ///
    /// - Parameter patch: the change.
    /// - Returns: Success.
    func setSettings(_ patch: SettingsPatch) async throws -> ActionDocument {
        calls.append("setSettings")
        document = PreferencesFixtures.settings(
            maximumItems: patch.maximumItems ?? document.retention.maximumItems,
            maximumAgeDays: patch.maximumAgeDays ?? document.retention.maximumAgeDays,
            syncEnabled: patch.syncEnabled ?? document.sync.isEnabled,
            pasteAutomatically: patch.pasteAutomatically ?? document.paste.isAutomatic)
        return .succeeded()
    }

    func clear(keepingPinned: Bool) async throws -> ActionDocument {
        calls.append("clear \(keepingPinned)")
        return .succeeded("cleared 3 entries")
    }

    func diagnostics() async throws -> DiagnosticsDocument {
        calls.append("diagnostics")
        return PreferencesFixtures.diagnostics()
    }

    // MARK: - SyncDaemon, unused here

    func peers() async throws -> PeersDocument { SyncFixtures.document() }

    func openPairing(seconds: UInt32) async throws -> PairingWindowDocument {
        PairingWindowDocument(port: 5555, expiresAt: SyncFixtures.now + 300)
    }

    func closePairing() async throws -> ActionDocument { .succeeded() }

    func pairWith(deviceID: String) async throws -> PairingProposalDocument {
        SyncFixtures.proposal(deviceID)
    }

    func confirmPairing(deviceID: String, accept: Bool) async throws -> ActionDocument { .succeeded() }

    func unpair(fingerprint: String) async throws -> ActionDocument { .succeeded() }

    func setLivePush(device: String, choice: String) async throws -> ActionDocument { .succeeded() }

    func syncNow() async throws -> ActionDocument { .succeeded() }

    func pairingRequests() async throws -> AsyncStream<PairingProposalDocument> { AsyncStream { _ in } }
}

/// Documents the daemon could have sent, for the non-Sync panes' tests.
enum PreferencesFixtures {
    /// A settings answer.
    ///
    /// - Parameters:
    ///   - maximumItems: The history length limit.
    ///   - maximumAgeDays: The history age limit.
    ///   - syncEnabled: Whether sync is on.
    ///   - isLockedOff: Whether sync is locked off.
    ///   - pasteAutomatically: Whether a chosen entry is pasted.
    ///   - historyProblem: Why the history's figures could not be read, if they were not.
    ///   - version: The interface version.
    /// - Returns: The document.
    static func settings(
        maximumItems: Int = 500,
        maximumAgeDays: Int = 30,
        syncEnabled: Bool = true,
        isLockedOff: Bool = false,
        pasteAutomatically: Bool = true,
        historyProblem: String? = nil,
        version: UInt32 = SkrepkaInterface.version
    ) -> SettingsDocument {
        SettingsDocument(
            retention: SettingsDocument.Retention(maximumItems: maximumItems, maximumAgeDays: maximumAgeDays),
            sync: SettingsDocument.Sync(isEnabled: syncEnabled, isLockedOff: isLockedOff),
            history: SettingsDocument.HistoryCounts(
                entries: 42, pinned: 3, images: 5, problem: historyProblem),
            protectedMarkers: ["x-kde-passwordManagerHint = secret"],
            paste: SettingsDocument.Paste(isAutomatic: pasteAutomatically),
            version: version
        )
    }

    /// A diagnostics answer.
    ///
    /// - Parameters:
    ///   - findings: The findings listed.
    ///   - isBlocking: Whether capture is blocked.
    ///   - isXWaylandFallback: Whether capture runs through XWayland.
    ///   - nativeWaylandCapture: The native Wayland capture state.
    /// - Returns: The document.
    static func diagnostics(
        findings: [DiagnosticsDocument.Finding] = [],
        isBlocking: Bool = false,
        isXWaylandFallback: Bool = false,
        nativeWaylandCapture: DiagnosticsDocument.Session.NativeWaylandCapture? = nil
    ) -> DiagnosticsDocument {
        DiagnosticsDocument(
            daemonVersion: "0.2.1",
            deviceFingerprint: "1A2B-3C4D",
            session: DiagnosticsDocument.Session(
                backend: isXWaylandFallback ? "xFixes" : "extDataControl",
                backendName: isXWaylandFallback ? "X11 (XFIXES)" : "ext-data-control-v1",
                waylandGlobals: [],
                waylandDisplay: "wayland-0",
                x11Display: isXWaylandFallback ? ":0" : nil,
                desktop: isXWaylandFallback ? "GNOME" : "KDE",
                isXWaylandFallback: isXWaylandFallback,
                problem: isBlocking ? "no data-control protocol" : nil,
                isBlocking: isBlocking,
                restarts: 0,
                nativeWaylandCapture: nativeWaylandCapture),
            network: DiagnosticsDocument.Network(
                responder: "avahi",
                responderProblem: nil,
                isPublished: true,
                syncPort: 5000,
                pairedCount: 1,
                sightedCount: 1),
            storage: DiagnosticsDocument.Storage(
                path: "/home/deck/.local/share/skrepka/history.sqlite",
                itemCount: 42,
                lastCapturedAt: nil,
                mode: "0600"),
            findings: findings
        )
    }

    /// A model that has read `document`.
    static func ready(_ document: SettingsDocument = settings()) -> PreferencesModel {
        PreferencesModel().applying(.loaded(.ready(document)), now: SyncFixtures.now)
    }
}
