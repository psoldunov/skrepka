import Foundation
import SkrepkaIPC
import Testing

@testable import SkrepkaLinuxUI

/// The picker holds one page of the history, not all of it.
///
/// It asked for everything on every change, opening and keystroke, and rebuilt
/// a widget tree per entry on GTK's loop thread, shown or not.
@Suite("Picker: one capped page", .timeLimit(.minutes(1)))
struct PickerPageTests {
    @Test("the history and a search are each asked for one page, with the daemon's total")
    func readsAreCapped() async throws {
        let daemon = PagedDaemon()
        let (events, report) = Self.pageEvents()
        var next = events.makeAsyncIterator()
        let link = PickerLink(connect: { daemon }, report: report)
        await link.start(retryingAfter: .seconds(60))

        let history = try #require(await next.next())
        link.search("hello")
        let results = try #require(await next.next())

        #expect(await daemon.historyLimits == [200])
        #expect(await daemon.searchLimits == [200])
        guard case .history(let page) = history, case .results(_, let matches) = results else {
            Issue.record("expected a history and then results, got \(history) and \(results)")
            return
        }
        #expect(page.total == PagedDaemon.total)
        #expect(matches.total == PagedDaemon.matches)
        await link.shutdown()
    }

    @Test("clearing the search reads the history, so the page opening paints is current")
    func aBlankSearchReadsTheHistory() async throws {
        let daemon = PagedDaemon()
        let (events, report) = Self.pageEvents()
        var next = events.makeAsyncIterator()
        let link = PickerLink(connect: { daemon }, report: report)
        await link.start(retryingAfter: .seconds(60))
        _ = try #require(await next.next())

        link.search("")
        let reply = try #require(await next.next())

        guard case .history = reply else {
            Issue.record("expected the history, got \(reply)")
            return
        }
        await link.shutdown()
    }

    @Test("a change under an open search still reads the history, which opening paints")
    func aChangeUnderASearchReadsTheHistory() async throws {
        let daemon = PagedDaemon()
        let (events, report) = Self.pageEvents()
        var next = events.makeAsyncIterator()
        let link = PickerLink(connect: { daemon }, report: report)
        await link.start(retryingAfter: .seconds(60))
        _ = try #require(await next.next())
        link.search("hello")
        _ = try #require(await next.next())

        link.refresh()
        let history = try #require(await next.next())
        let results = try #require(await next.next())

        guard case .history = history, case .results = results else {
            Issue.record("expected the history and then the search, got \(history) and \(results)")
            return
        }
        await link.shutdown()
    }

    @Test("a hidden picker draws no reply")
    func hiddenDrawsNothing() {
        #expect(!PickerModel().draws(replyTo: "", isVisible: false))
        #expect(!PickerModel(query: "abc").draws(replyTo: "", isVisible: false))
        #expect(!PickerModel(query: "abc").draws(replyTo: "abc", isVisible: false))
    }

    @Test("a visible picker draws only the reply to what the field holds")
    func visibleDrawsItsOwnQuery() {
        #expect(PickerModel().draws(replyTo: "", isVisible: true))
        #expect(PickerModel(query: "abc").draws(replyTo: "abc", isVisible: true))
        #expect(!PickerModel(query: "abc").draws(replyTo: "ab", isVisible: true))
        #expect(!PickerModel(query: "abc").draws(replyTo: "", isVisible: true))
    }

    @Test("the model keeps the daemon's total, less each row deleted")
    func totalFollowsTheRows() {
        let rows = [PagedDaemon.clip("a"), PagedDaemon.clip("b")]
        let model = PickerModel().withRows(rows, total: 9812).withQuery("x").movingSelection(by: 1)

        #expect(model.total == 9812)
        #expect(model.removing(hash: "a").total == 9811)
    }

    @Test("a total that changed is drawn even when the page did not")
    func aNewTotalIsDrawn() {
        let rows = [PagedDaemon.clip("a")]
        let model = PickerModel().withRows(rows, total: 300)

        #expect(model.needsDrawing(rows, total: 299, overFailure: false))
        #expect(!model.needsDrawing(rows, total: 300, overFailure: false))
    }

    @Test("the count says how much of the total is on screen")
    func countLabel() {
        let english = Locale(identifier: "en_US")
        func text(_ shown: Int, _ total: Int, _ hasQuery: Bool) -> String? {
            PickerSearchBar.countText(shown: shown, total: total, hasQuery: hasQuery, locale: english)
        }

        #expect(text(200, 9812, false) == "200 of 9,812")
        #expect(text(200, 450, true) == "200 of 450")
        #expect(text(7, 7, true) == "7")
        #expect(text(7, 7, false) == nil)
    }

    /// The history and search replies a link reports, in order.
    ///
    /// - Returns: The stream, and the `report` that feeds it.
    static func pageEvents() -> (AsyncStream<PickerEvent>, PickerLink.Report) {
        let (stream, sink) = AsyncStream<PickerEvent>.makeStream()
        return (
            stream,
            { event in
                switch event {
                case .history, .results, .unreachable: sink.yield(event)
                case .preview, .settings, .copied, .failed, .transfers: break
                }
            }
        )
    }
}

/// A daemon with more entries than a page, which records the limits asked of it.
actor PagedDaemon: PickerDaemon {
    static let total = 9812
    static let matches = 450

    private(set) var historyLimits: [UInt32] = []
    private(set) var searchLimits: [UInt32] = []

    /// One text entry.
    ///
    /// - Parameter hash: Its content hash.
    /// - Returns: The entry.
    static func clip(_ hash: String) -> ClipDocument {
        ClipDocument(
            contentHash: hash,
            preview: hash,
            kind: "text",
            isPinned: false,
            createdAt: Date(timeIntervalSince1970: 0),
            byteCount: 1,
            representations: ["public.utf8-plain-text"]
        )
    }

    /// Records the limit and answers one entry of ``total``.
    ///
    /// - Parameter limit: The most entries asked for.
    /// - Returns: The page.
    func history(limit: UInt32) async throws -> HistoryDocument {
        historyLimits.append(limit)
        return HistoryDocument(clips: [Self.clip("a")], total: Self.total)
    }

    /// Records the limit and answers one entry of ``matches``.
    ///
    /// - Parameters:
    ///   - query: What to look for; ignored.
    ///   - limit: The most entries asked for.
    /// - Returns: The page.
    func search(_ query: String, limit: UInt32) async throws -> HistoryDocument {
        searchLimits.append(limit)
        return HistoryDocument(clips: [Self.clip("b")], total: Self.matches)
    }

    /// Succeeds.
    ///
    /// - Parameters:
    ///   - selector: The entry; ignored.
    ///   - style: The style; ignored.
    /// - Returns: Success.
    func copy(_ selector: ClipSelector, style: CopyStyle) async throws -> ActionDocument {
        .succeeded()
    }

    /// Succeeds.
    ///
    /// - Parameters:
    ///   - selector: The entry; ignored.
    ///   - pinned: The state; ignored.
    /// - Returns: Success.
    func setPinned(_ selector: ClipSelector, _ pinned: Bool) async throws -> ActionDocument {
        .succeeded()
    }

    /// Succeeds.
    ///
    /// - Parameter selector: The entry; ignored.
    /// - Returns: Success.
    func delete(_ selector: ClipSelector) async throws -> ActionDocument {
        .succeeded()
    }

    /// Never has a picture.
    ///
    /// - Parameters:
    ///   - selector: The entry; ignored.
    ///   - maxBytes: The limit; ignored.
    /// - Returns: Nothing.
    /// - Throws: Always.
    func preview(_ selector: ClipSelector, maxBytes: UInt32) async throws -> PreviewDocument {
        throw IPCError.noReply(member: SkrepkaInterface.Member.preview.name)
    }

    /// Ends at once without a change.
    ///
    /// - Returns: A finished stream.
    func historyChanges() async throws -> AsyncStream<Void> {
        AsyncStream { $0.finish() }
    }
}
