import AppKit
import Foundation
import Observation
import SkrepkaCore
import SkrepkaSync
import SwiftUI

/// Wires the pieces together: store, capture loop, hotkey, menu bar, picker.
///
/// Everything long-lived hangs off this one object, so there is exactly one
/// place to look for "what owns what".
@MainActor
@Observable
final class AppCoordinator {
    let preferences: Preferences
    let store: HistoryStore
    /// Non-nil when construction failed; surfaced in Settings rather than
    /// swallowed, because a store that failed to open means no history at all.
    private(set) var startupError: String?
    /// Where history actually landed, for the diagnostics pane. In-memory when
    /// the on-disk store could not be opened.
    let storage: DiagnosticsSnapshot.Storage
    /// What the capture loop has been doing. Drives the menu bar badge and the
    /// diagnostics pane.
    let captureHealth = CaptureHealth()

    // Internal rather than private: `AppCoordinator+Diagnostics.swift` is the
    // other half of this type, and Swift scopes `private` to the file.
    let gatherer = DiagnosticsGatherer()
    let watcher: ClipboardWatcher
    /// Sync, as the app shows and steers it. Touches no network until the user
    /// switches sync on.
    let sync: SyncModel
    var statusItem: StatusItemController?
    var welcomeWindow: WelcomeWindowController?

    private let pasteService: PasteService
    private let pickerModel: PickerModel
    private let panelController: PickerPanelController
    /// Created in `start()` so Settings receives the initialized coordinator.
    private var settingsWindow: SettingsWindowController?
    private static let maximumPendingDecisions = 2
    private let intake = CaptureIntake()
    private var captureTask: Task<Void, Never>?
    /// The app that should receive a paste, captured before opening the picker.
    private var pasteTarget: NSRunningApplication?
    private var pasteChoices = PasteChoices()
    /// Skrepka asks for Accessibility at most once per launch, at the moment the
    /// user actually needs it — not on a cold first run, when the request has
    /// no context.
    private var hasRequestedAccessibility = false
    /// Guards against stacking alerts if several pastes fail in a row.
    private var isPresentingNotice = false

    /// Constructs the app services and connects them to the clipboard watcher.
    init() {
        let preferences = Preferences()
        self.preferences = preferences

        let opened = Self.openStore(retention: preferences.retentionPolicy)
        store = opened.store
        startupError = opened.startupError
        storage = opened.storage
        // Set before anything is captured or received, so every removal of a
        // row from here on removes the files received for it.
        let fileCache = FileCache.application()
        store.fileCache = fileCache

        let appActivations = WorkspaceAppActivations()
        watcher = ClipboardWatcher(
            source: PasteboardReader(),
            rules: preferences.captureRules,
            sourceProvider: { await appActivations.observe() }
        )
        pasteService = PasteService(watcher: watcher, fileCache: fileCache)
        let transferProgress = TransferProgress()
        pickerModel = PickerModel(
            store: store,
            captureHealth: captureHealth,
            transfers: transferProgress,
            fileLimit: { [preferences] in preferences.maximumFileSyncBytes }
        )
        let panelController = PickerPanelController(model: pickerModel)
        self.panelController = panelController
        sync = SyncModel(
            preferences: preferences,
            store: store,
            receiver: LivePushReceiver(
                pasteService: pasteService,
                // Read through a closure rather than handed the controller: the
                // receiver's one rule about the picker is "not while it is
                // open", and that needs a boolean rather than a panel.
                isPickerVisible: { panelController.isVisible }
            ),
            transferProgress: transferProgress
        )
    }

    // MARK: - Lifecycle

    func start() {
        settingsWindow = SettingsWindowController(coordinator: self)
        pickerModel.onChoose = { [weak self] item, style in
            self?.choose(item, style: style)
        }
        pickerModel.onDismiss = { [weak self] in
            self?.panelController.dismiss()
        }

        statusItem = StatusItemController(
            actions: .init(
                showPicker: { [weak self] in self?.togglePicker() },
                openSettings: { [weak self] in self?.openSettings() },
                openDiagnostics: { [weak self] in self?.openSettings(tab: .diagnostics) },
                clearHistory: { [weak self] in self?.confirmClearHistory() },
                quit: { NSApp.terminate(nil) }
            )
        )

        HotKeyService.register { [weak self] in
            self?.togglePicker()
        }

        // Files left behind by rows removed while the app was not running.
        store.sweepFileCache()
        Task { [store] in await RetentionPolicy.keepSweeping { store.sweepRetention() } }
        startCaptureLoop()
        refreshHealth()
        showWelcomeIfNeeded()
        sync.start()
    }

    /// Stops accepting clipboard changes and drops file copies still being read.
    func stop() {
        captureTask?.cancel()
        captureTask = nil
        Task { [sync, watcher, intake] in
            await intake.stop()
            await watcher.stop()
            await sync.stop()
        }
    }

    /// Re-reads preferences after the user changes them in Settings.
    func preferencesChanged() {
        store.retention = preferences.retentionPolicy
        let rules = preferences.captureRules
        Task { await watcher.updateRules(rules) }
        statusItem?.refreshShortcut()
    }

    // MARK: - Capture

    /// Starts recording watcher decisions and offers eligible stored copies to peers.
    private func startCaptureLoop() {
        captureTask = Task { [weak self, watcher] in
            let stream = await watcher.start(maximumPendingDecisions: Self.maximumPendingDecisions)
            for await decision in stream {
                guard !Task.isCancelled, let self else { return }
                reportCapture(decision)
                await intake.take(decision, from: watcher, into: self)
            }
        }
    }

    // MARK: - Picker

    private func togglePicker() {
        if panelController.isVisible {
            panelController.dismiss()
            return
        }
        // Captured before the panel appears. The panel is non-activating so this
        // stays correct, but reading it up front removes the ordering question.
        pasteTarget = Self.pasteTarget(frontmost: NSWorkspace.shared.frontmostApplication)
        panelController.show()
    }

    /// The app a paste should go to, or nil when there is nobody sensible.
    ///
    /// Skrepka itself has to be rejected: the clear-history alert and the
    /// paste-failed notice both call `NSApp.activate()`, so the hotkey can
    /// easily be pressed while Skrepka is frontmost. Pasting into Skrepka would
    /// activate it, send ⌘V nowhere, and report success — the user loses their
    /// original app *and* the paste. Nil instead makes `PasteService` say so.
    private static func pasteTarget(frontmost: NSRunningApplication?) -> NSRunningApplication? {
        guard frontmost?.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }
        return frontmost
    }

    /// Copies the picked entry and pastes it into ``pasteTarget`` in `style`.
    private func choose(_ item: ClipSummary, style: PasteStyle) {
        panelController.dismiss()

        guard let contents = store.contents(for: item.id), let origin = store.origin(for: item.id) else {
            presentNotice("That entry could not be loaded.")
            return
        }

        let choice = pasteChoices.choose(changeCount: NSPasteboard.general.changeCount)
        let target = pasteTarget
        let shouldPaste = preferences.pasteAutomatically
        let didPrompt = shouldPaste && requestAccessibilityIfNeeded()
        let row = PastePlan.Row(
            kind: item.kind,
            contents: contents,
            text: item.text,
            contentHash: origin.contentHash,
            isForeign: origin.isForeign
        )
        Task { [pasteService] in
            guard let items = await pasteService.items(for: row, style: style) else {
                presentNotice("That entry has nothing to paste on this Mac.")
                return
            }
            let outcome = await pasteService.deliver(
                PasteService.Request(
                    items: items,
                    sourceBundleID: item.sourceBundleID,
                    target: target,
                    shouldPaste: shouldPaste,
                    staysOnThisMac: false,
                    isConcealed: item.isConcealed,
                    mayWrite: { changeCount, _ in
                        self.pasteChoices.mayWrite(choice, currentChangeCount: changeCount)
                    }
                )
            )

            if case .copiedOnly(let reason) = outcome, let reason, !didPrompt, pasteChoices.isLatest(choice) {
                presentNotice(reason)
            }
        }
    }

    // MARK: - Permissions

    /// Shows the system Accessibility prompt the first time a paste needs it.
    ///
    /// - Returns: true when the prompt was shown just now.
    private func requestAccessibilityIfNeeded() -> Bool {
        guard !AccessibilityPermission.isTrusted, !hasRequestedAccessibility else { return false }
        hasRequestedAccessibility = true
        AccessibilityPermission.requestIfNeeded()
        return true
    }

    /// Tells the user why the entry was copied rather than pasted.
    private func presentNotice(_ message: String) {
        guard !isPresentingNotice else { return }
        isPresentingNotice = true
        defer { isPresentingNotice = false }

        if UserAlert.confirmOpeningAccessibilitySettings(reason: message) {
            AccessibilityPermission.openSettings()
        }
    }

    // MARK: - Menu actions

    func openSettings(tab: SettingsTab = .general) {
        settingsWindow?.show(tab: tab)
    }

    /// Invalidates pending captures before clearing the requested history subset.
    /// - Parameter keepingPinned: Whether pinned entries survive the clear.
    func clearHistory(keepingPinned: Bool) async {
        await intake.invalidate()
        store.clear(keepingPinned: keepingPinned)
    }

    /// Asks for confirmation before clearing unpinned history.
    private func confirmClearHistory() {
        guard UserAlert.confirmClearingHistory() else { return }
        Task { await clearHistory(keepingPinned: true) }
    }
}

// MARK: - Recorded copies

extension AppCoordinator: CaptureSink {
    var fileLimit: Int { preferences.maximumFileSyncBytes }

    func noteCopy(_ contentHash: String) async -> CopyTicket { await sync.session.copied(contentHash) }

    func noteRefusedCopy() async { await sync.session.copied(nil) }

    func record(_ item: ClipItem) async -> ClipItem? {
        await store.capture(item) ? item : nil
    }

    func recordUnread(_ item: ClipItem) -> ClipItem? {
        store.captureUnread(item) ? item : nil
    }

    func offer(_ item: ClipItem, ticket: CopyTicket) async {
        guard let stored = store.livePushSummary(for: item) else { return }
        await ticket.offer { item.livePush(storedAs: stored, from: $0) }
    }
}
