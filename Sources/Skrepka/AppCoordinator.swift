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
    /// Where files received from peers are written. Nil when the system names
    /// no caches folder; a synced file row then pastes its files' names.
    let fileCache: FileCache?
    /// What the capture loop has been doing. Drives the menu bar badge and the
    /// diagnostics pane.
    let captureHealth = CaptureHealth()

    // Internal rather than private: `AppCoordinator+Diagnostics.swift` is the
    // other half of this type, and Swift scopes `private` to the file.
    let gatherer = DiagnosticsGatherer()
    let watcher: ClipboardWatcher
    /// Everything sync owns: identity, the two listeners, discovery, one link
    /// per paired peer. Built here so there stays exactly one place to look for
    /// what owns what; it does nothing until the user switches sync on.
    let sync: SyncCoordinator
    var statusItem: StatusItemController?
    var welcomeWindow: WelcomeWindowController?

    private let pasteService = PasteService()
    private let pickerModel: PickerModel
    private let panelController: PickerPanelController
    /// Created in `start()` so Settings receives the initialized coordinator.
    private var settingsWindow: SettingsWindowController?
    private static let maximumPendingDecisions = 2
    private let fileCapture = BoundedFileCapture()
    private var captureTask: Task<Void, Never>?
    /// The app that should receive a paste, captured before opening the picker.
    private var pasteTarget: NSRunningApplication?
    /// Skrepka asks for Accessibility at most once per launch, at the moment the
    /// user actually needs it — not on a cold first run, when the request has
    /// no context.
    private var hasRequestedAccessibility = false
    /// Guards against stacking alerts if several pastes fail in a row.
    private var isPresentingNotice = false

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
        self.fileCache = fileCache

        watcher = ClipboardWatcher(
            source: PasteboardReader(),
            rules: preferences.captureRules,
            sourceProvider: {
                // NSWorkspace carries no main-actor annotation in the macOS 26
                // SDK, so reading it from the watcher actor is sanctioned.
                NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            }
        )
        let transferProgress = TransferProgress()
        pickerModel = PickerModel(
            store: store,
            captureHealth: captureHealth,
            transfers: transferProgress,
            fileLimit: { [preferences] in preferences.maximumFileSyncBytes }
        )
        let panelController = PickerPanelController(model: pickerModel)
        self.panelController = panelController
        sync = SyncCoordinator(
            preferences: preferences,
            store: store,
            livePushReceiver: LivePushReceiver(
                watcher: watcher,
                fileCache: fileCache,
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
        startCaptureLoop()
        refreshHealth()
        showWelcomeIfNeeded()
        Task { [sync] in await sync.start() }
    }

    /// Stops accepting clipboard changes and invalidates pending file offers.
    func stop() {
        fileCapture.stop()
        captureTask?.cancel()
        captureTask = nil
        Task { [sync, watcher] in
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
        captureTask = Task { [weak self, watcher, store] in
            let stream = await watcher.start(maximumPendingDecisions: Self.maximumPendingDecisions)
            for await decision in stream {
                guard !Task.isCancelled, let self else { return }
                reportCapture(decision)
                let isFile = decision.item?.kind.isFileSystemEntry == true
                let fileChangeCount = await currentFileChangeCount(for: decision.item)
                if fileChangeCount != nil { sync.noteUnrecordedCopy(decision.item?.contentHash) }
                await fileCapture.process(
                    decision,
                    fileLimit: preferences.maximumFileSyncBytes,
                    capture: { await store.capture($0) },
                    offer: { [weak self] item in
                        guard let self,
                            !item.kind.isFileSystemEntry
                                || NSPasteboard.general.changeCount == fileChangeCount
                        else { return }
                        guard store.mayOfferLivePush(forContentHash: item.contentHash) else {
                            return sync.noteUnrecordedCopy(item.contentHash)
                        }
                        sync.offerLivePush(item)
                    },
                    unrecorded: { [weak self] hash in
                        if !isFile { self?.sync.noteUnrecordedCopy(hash) }
                    })
            }
        }
    }

    /// Returns the watcher's observed count when the file copy still owns the clipboard.
    private func currentFileChangeCount(for item: ClipItem?) async -> Int? {
        guard let item, item.kind.isFileSystemEntry,
            let count = await watcher.observedChangeCount(forFile: item.id),
            NSPasteboard.general.changeCount == count
        else { return nil }
        return count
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

        guard let contents = store.contents(for: item.id) else {
            presentNotice("That entry could not be loaded.")
            return
        }

        let target = pasteTarget
        let shouldPaste = preferences.pasteAutomatically
        // The system prompt already offers to open Settings, so Skrepka's own
        // notice would just stack a second dialog on top of it.
        let didPrompt = shouldPaste && requestAccessibilityIfNeeded()
        let foreignRow = foreignFileRow(for: item, contents: contents, style: style)
        Task { [pasteService, watcher, fileCache] in
            // Before the pause: a synced file row writes its files first.
            let fileItems = await Self.fileItems(for: foreignRow, cache: fileCache)
            // Skrepka is about to own the pasteboard; do not re-record our own write.
            await watcher.pause()
            let outcome = await pasteService.deliver(
                PasteService.Request(
                    contents: contents,
                    fileItems: fileItems,
                    plainText: item.text,
                    style: style,
                    sourceBundleID: item.sourceBundleID,
                    target: target,
                    shouldPaste: shouldPaste,
                    staysOnThisMac: false,
                    isConcealed: item.isConcealed
                )
            )
            await watcher.resume()

            if case .copiedOnly(let reason) = outcome, let reason, !didPrompt {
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

    private func confirmClearHistory() {
        guard UserAlert.confirmClearingHistory() else { return }
        store.clear(keepingPinned: true)
    }
}
