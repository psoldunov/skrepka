import Foundation
import SkrepkaIPC
import Testing

@testable import SkrepkaLinuxUI

/// Blank history grows a page at a time from the end of the list: image rows
/// have no searchable text, so scrolling is the only way to reach an old one.
@Suite("Picker: further pages of blank history", .timeLimit(.minutes(1)))
struct PickerPagingTests {
    @Test("the end of blank history asks for one page more than is shown")
    func theEndAsksForMore() {
        let first = PickerPaging()

        #expect(first.limit == 200)
        #expect(first.afterEnd(shown: 200, total: 450, query: "")?.limit == 400)
        #expect(first.afterEnd(shown: 399, total: 450, query: "")?.limit == 599)
    }

    @Test("a search, and a history already shown whole, ask for nothing")
    func nothingMoreToAsk() {
        #expect(PickerPaging().afterEnd(shown: 200, total: 450, query: "a") == nil)
        #expect(PickerPaging().afterEnd(shown: 450, total: 450, query: "") == nil)
        #expect(PickerPaging().afterEnd(shown: 0, total: 0, query: "") == nil)
    }

    @Test("a reply longer than the opening asked for is cut to it")
    func aLateLongReplyIsCut() {
        let clips = (0..<400).map { PagedDaemon.clip("\($0)") }
        let page = PickerPaging().page(of: HistoryDocument(clips: clips, total: 450))

        #expect(page.clips == Array(clips.prefix(200)))
        #expect(page.total == 450)
    }

    @Test("only rows added after the built ones are appended")
    func appendedRows() {
        let rows = ["a", "b", "c"].map { PagedDaemon.clip($0) }

        #expect(PickerPaging.appendStart(built: Array(rows.prefix(2)), next: rows) == 2)
        #expect(PickerPaging.appendStart(built: rows, next: rows) == nil)
        #expect(PickerPaging.appendStart(built: [], next: rows) == nil)
        #expect(PickerPaging.appendStart(built: [rows[1]], next: rows) == nil)
    }

    @Test("the longer history is kept through a change, until the next opening")
    func theLinkKeepsThePage() async throws {
        let daemon = PagedDaemon()
        let (events, report) = PickerPageTests.pageEvents()
        var next = events.makeAsyncIterator()
        let link = PickerLink(connect: { daemon }, report: report)
        await link.start(retryingAfter: .seconds(60))
        _ = try #require(await next.next())

        link.showHistory(limit: 400)
        _ = try #require(await next.next())
        link.refresh()
        _ = try #require(await next.next())
        link.firstPage()
        link.refresh()
        _ = try #require(await next.next())

        #expect(await daemon.historyLimits == [200, 400, 400, 200])
        await link.shutdown()
    }

    @Test("a search puts the history back on its first page")
    func aSearchStartsOver() async throws {
        let daemon = PagedDaemon()
        let (events, report) = PickerPageTests.pageEvents()
        var next = events.makeAsyncIterator()
        let link = PickerLink(connect: { daemon }, report: report)
        await link.start(retryingAfter: .seconds(60))
        _ = try #require(await next.next())

        link.showHistory(limit: 400)
        _ = try #require(await next.next())
        link.search("hello")
        _ = try #require(await next.next())
        link.search("")
        _ = try #require(await next.next())

        #expect(await daemon.historyLimits == [200, 400, 200])
        await link.shutdown()
    }
}
