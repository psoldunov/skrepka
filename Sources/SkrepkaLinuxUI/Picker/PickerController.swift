import CGtk4
import Foundation
import SkrepkaIPC

/// The picker, assembled: the window, daemon link and model.
/// This is the whole surface the app shell drives — build it hidden, prefetch,
/// and open it on the hotkey. Everything the daemon says arrives on the
/// concurrency pool and is applied here on GTK's loop thread through a
/// ``MainLoopInbox``, so no widget is ever touched off that thread.
public final class PickerController {
    /// Opens Settings; the picker closes first. Wired by the app shell.
    public var onOpenSettings: (() -> Void)?
    var paster: (any PasteHandling)?

    let window: PaletteWindow
    private let link: PickerLink
    // periphery:ignore - held, never read: dropping the watch detaches it from the loop
    private var watch: MainLoopWatch<PickerEvent>?
    private let thumbnails = ThumbnailCache()

    private var model = PickerModel()
    /// The latest page of the history, so opening the picker paints it from
    /// cache before any search runs.
    private var history = HistoryDocument(clips: [], total: 0)
    /// The rows currently on screen, by hash, for the context menu's pin state.
    private var documents: [String: ClipDocument] = [:]
    private var previewRequests = PreviewRequests()
    private var appearance = AppearancePreference.unknown
    /// The panel's sizes, at the interface size in force.
    private var metrics = PaletteMetrics.standard
    /// Whether the pointer has moved since the picker opened. Hover selects only
    /// once it has, so a pointer that the surface merely mapped under does not
    /// pull the selection off the top row.
    private var hoverArmed = false
    /// The choice whose copy reply may still close the picker and paste.
    private var choice = PickerChoice()
    /// Retains the demo's one-shot menu timer for its lifetime.
    var menuTimer: LoopTimer?

    /// - Parameter connect: opens a fresh daemon proxy — `SkrepkaBus.proxy(on:)`
    ///   in the app, a fake in the demo and tests.
    public init(connect: @escaping @Sendable () async throws -> any PickerDaemon) throws {
        window = try PaletteWindow()
        // Not stored: the watch holds the inbox, and the link's report closure
        // holds it too.
        let inbox = try MainLoopInbox<PickerEvent>()
        link = PickerLink(connect: connect, report: { inbox.post($0) })
        watch = try MainLoopWatch(inbox: inbox) { [weak self] event in self?.handle(event) }
        wire()
        restyle()
    }

    private func wire() {
        window.onCommand = { [weak self] command in self?.handle(command) }
        window.panel.searchBar.onQueryChanged = { [weak self] query in self?.query(query) }
        window.panel.list.onActivate = { [weak self] hash in self?.choose(hash, style: .rich) }
        window.panel.list.onHover = { [weak self] hash in self?.hover(hash) }
        window.panel.list.onPointerMoved = { [weak self] in self?.hoverArmed = true }
        window.panel.list.onPin = { [weak self] hash in self?.pin(hash) }
        window.panel.list.onCopyPlain = { [weak self] hash in self?.choose(hash, style: .plain) }
        window.panel.list.onDelete = { [weak self] hash in self?.delete(hash) }
        window.panel.footer.onOpenSettings = { [weak self] in
            self?.hide()
            self?.onOpenSettings?()
        }
    }

    // MARK: - Lifecycle

    /// Builds nothing new — the window is already hidden and built — and starts
    /// the link prefetching and watching. `.medium` because a task spawned from
    /// GTK's thread is otherwise given a priority libdispatch then refuses.
    public func start() {
        let link = link
        Task(priority: .medium) { await link.start() }
    }

    /// Opens the picker on the cached history, superseding anything chosen
    /// before.
    public func show() {
        choice = choice.settled()
        paster?.cancel()
        previewRequests = previewRequests.reopened()
        link.opened()
        hoverArmed = false
        model = PickerModel(rows: history.clips, total: history.total).reset()
        window.panel.footer.showError(nil)
        window.panel.searchBar.text = ""
        render(rebuild: true)
        window.present()
    }

    public func hide() { window.close() }

    public func toggle() {
        if window.isVisible {
            hide()
        } else {
            show()
        }
    }

    public var isVisible: Bool { window.isVisible }

    public func apply(_ appearance: AppearancePreference) {
        self.appearance = appearance
        restyle()
    }

    /// Redraws the picker at `scale`: its stylesheet, window, rows and pictures.
    /// A hidden one draws its rows when it next opens.
    public func apply(_ scale: InterfaceScale) {
        let next = PaletteMetrics(scale: scale)
        guard next != metrics else { return }
        metrics = next
        thumbnails.resize(for: next)
        window.apply(next)
        restyle()
        if isVisible { render(rebuild: true) }
    }

    /// Reloads the stylesheet for the appearance and scale in force.
    private func restyle() {
        let isDark = appearance.resolvesDark
        PickerStyle.apply(appearance, isDark: isDark, scale: metrics.scale)
        window.panel.apply(isDark: isDark)
    }

    // MARK: - Intent

    private func query(_ text: String) {
        model = model.withQuery(text)
        window.panel.footer.showError(nil)
        link.search(text)
    }

    private func handle(_ command: PickerCommand) {
        let (next, effect) = model.handling(command)
        if next != model {
            model = next
            render(rebuild: false)
        }
        guard let effect else { return }
        switch effect {
        case .choose(let hash, let style): choose(hash, style: style)
        case .setPinned(let hash, let pinned): link.setPinned(hash: hash, pinned: pinned)
        case .delete(let hash): delete(hash)
        case .dismiss: hide()
        }
    }

    private func hover(_ hash: String) {
        guard hoverArmed else { return }
        let next = model.selecting(hash: hash)
        guard next != model else { return }
        model = next
        render(rebuild: false)
    }

    /// Asks for `hash` to be copied in `style`. A paste still waiting for an
    /// earlier choice is dropped.
    private func choose(_ hash: String, style: CopyStyle) {
        choice = choice.choosing()
        window.cancelModifierWait()
        paster?.cancel()
        window.panel.footer.showError(nil)
        link.refreshSettings()
        link.copy(hash: hash, style: style, choice: choice.latest)
    }

    /// Toggles a row's pin from the context menu, reading its current state.
    private func pin(_ hash: String) {
        guard let document = documents[hash] else { return }
        link.setPinned(hash: hash, pinned: !document.isPinned)
    }

    /// Deletes a row — from the menu or Alt+Backspace. The list updates at once
    /// with the selection moved to the neighbour; the daemon confirms.
    private func delete(_ hash: String) {
        window.panel.footer.showError(nil)
        model = model.removing(hash: hash)
        render(rebuild: true)
        link.delete(hash: hash)
    }
}

// MARK: - Applying daemon events, and rendering

// An extension for length alone: the class body is the controller's state and
// the intent it sends, this is what comes back and how it is drawn. Same file,
// so the private state stays private.
extension PickerController {
    private func handle(_ event: PickerEvent) {
        switch event {
        case .history, .results, .preview, .transfers: applyList(event)
        case .settings, .copied, .failed, .unreachable: applyOutcome(event)
        }
    }

    /// What the daemon said about the rows in `event`: which there are, their
    /// pictures, and how far each arriving one has got.
    private func applyList(_ event: PickerEvent) {
        switch event {
        case .history(let page):
            history = page
            if model.draws(replyTo: "", isVisible: isVisible) { apply(page) }
        case .results(let query, let page):
            if model.draws(replyTo: query, isVisible: isVisible) { apply(page) }
        case .preview(let hash, let document):
            store(preview: document, for: hash)
        case .transfers(let fractions):
            window.panel.list.showTransfers(fractions)
        case .settings, .copied, .failed, .unreachable:
            break
        }
    }

    /// What became of something the user asked for, in `event`. A copy reply
    /// for a superseded choice, or a dismissed picker, leaves the entry copied
    /// and nothing else.
    private func applyOutcome(_ event: PickerEvent) {
        switch event {
        case .settings(let automatically):
            window.panel.footer.showPasteAutomatically(automatically)
            paster?.setAutomaticPasteEnabled(automatically)
        case .copied(let id, let automatically):
            guard choice.completes(id, isVisible: isVisible) else { return }
            choice = choice.settled()
            PickerPasteAction.complete(
                isAutomatic: automatically,
                paster: paster,
                afterModifiersReleased: window.afterModifiersReleased,
                hide: hide)
        case .failed(let message):
            window.panel.footer.showError(message)
        case .unreachable(let headline, let detail):
            window.panel.showEmpty(.unreachable(headline: headline, detail: detail))
        case .history, .results, .preview, .transfers:
            break
        }
    }

    /// Draws `page`, unless it is what is already on screen — see
    /// `PickerModel.needsDrawing`. Re-rendering identical rows would rebuild the
    /// widgets and re-commit the layer surface for nothing, and a layer surface
    /// that re-configures under a keystroke can drop it. A failure on screen is
    /// always drawn over.
    private func apply(_ page: HistoryDocument) {
        guard model.needsDrawing(page.clips, total: page.total, overFailure: window.panel.isShowingFailure)
        else { return }
        model = model.withRows(page.clips, total: page.total)
        render(rebuild: true)
    }

    /// Caches the picture in `document` for `hash`, and redraws an open picker.
    private func store(preview document: PreviewDocument, for hash: String) {
        let texture = document.bytes.flatMap { thumbnails.store(hash: hash, data: $0) }
        previewRequests = previewRequests.answered(hash, .init(document, decoded: texture != nil))
        if texture != nil, isVisible { render(rebuild: true) }
    }

    // MARK: - Rendering

    /// Draws the model, rebuilding every row when `rebuild` is true and moving
    /// the selection alone otherwise.
    private func render(rebuild: Bool) {
        let rows = model.rows
        documents = Dictionary(rows.map { ($0.contentHash, $0) }, uniquingKeysWith: { first, _ in first })
        if rows.isEmpty {
            window.panel.showEmpty(model.query.isEmpty ? .noHistory : .noMatches)
        } else {
            window.panel.showList()
            if rebuild {
                let now = Date()
                window.panel.list.setRows(
                    rows,
                    text: { PickerRowTextBuilder.make($0, now: now) },
                    texture: { [thumbnails] in thumbnails.texture(for: $0.contentHash) })
                requestPreviews(rows)
            }
            window.panel.list.select(index: model.selectedIndex)
        }
        window.panel.searchBar.showResults(
            shown: rows.count, total: model.total, hasQuery: !model.query.isEmpty)
        window.resize(for: rows)
    }

    /// Asks for the pictures of the first rows that have one and are not cached,
    /// once each — the macOS list prefetches the first twenty for the same
    /// reason, so scrolling does not stutter fetching them one at a time.
    private func requestPreviews(_ rows: [ClipDocument]) {
        for document in rows.prefix(20) where document.hasPreview && !document.isConcealed {
            let hash = document.contentHash
            guard !thumbnails.contains(hash), previewRequests.needsAsking(hash) else { continue }
            previewRequests = previewRequests.asking(hash)
            link.preview(hash: hash)
        }
    }
}
