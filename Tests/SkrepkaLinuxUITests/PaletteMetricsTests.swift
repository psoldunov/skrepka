import Foundation
import SkrepkaCore
import Testing

@testable import SkrepkaLinuxUI

/// The palette's fit on the screen it opens on.
///
/// Pinned because the failure is invisible from a Mac: the metrics were drawn
/// for a laptop display, the Linux test rig is a Steam Deck at **1280×800**,
/// and a palette that is 40 pixels too tall there is clipped rather than
/// scrolled. Nothing in a view test would notice.
@Suite("Palette metrics")
struct PaletteMetricsTests {
    /// The Deck in Desktop Mode, which is the screen Phase 7 is written
    /// against.
    private static let deckHeight: Int32 = 800

    /// The panel's height for rows `rowHeights` tall on the Deck.
    private static func height(_ rowHeights: [Int32]) -> Int32 {
        let metrics = PaletteMetrics.standard
        let wanted = metrics.wantedHeight(rowHeights: rowHeights)
        return metrics.frame(wantedHeight: wanted, outputWidth: 1280, outputHeight: deckHeight).height
    }

    @Test("A long history never grows past two thirds of the screen")
    func longHistoryIsCappedByTheScreen() {
        #expect(Self.height(Array(repeating: 46, count: 200)) == 533)
    }

    @Test("On the Deck the screen binds before the Mac's maximum")
    func theDeckIsTheBindingConstraint() {
        // 800 × 2/3 = 533, which is under the Mac's 540. If this ever inverts,
        // the cap has stopped doing anything on the one machine it was added
        // for.
        #expect(
            PaletteMetrics.standard.ceiling(outputHeight: Self.deckHeight)
                < PaletteMetrics.standard.maximumHeight)
    }

    @Test("On a tall desktop the fixed maximum binds instead")
    func aTallScreenDoesNotGrowThePalette() {
        // The cap exists to stop a small screen being swallowed, not to make
        // the palette bigger on a large one.
        #expect(PaletteMetrics.standard.ceiling(outputHeight: 2160) == PaletteMetrics.standard.maximumHeight)
    }

    @Test("An unknown screen falls back to the Mac's maximum")
    func unknownOutputUsesTheFixedMaximum() {
        // GDK reports 0 before the display is open, and a daemon that starts
        // before its compositor sees exactly that.
        #expect(PaletteMetrics.standard.ceiling(outputHeight: 0) == PaletteMetrics.standard.maximumHeight)
    }

    @Test("A screen too small for the minimum still gets the minimum")
    func absurdlySmallScreensGetTheMinimum() {
        // A palette shorter than its own chrome is not a smaller palette.
        #expect(PaletteMetrics.standard.ceiling(outputHeight: 100) == PaletteMetrics.standard.minimumHeight)
    }

    @Test("An empty history has the height of its message, and a few rows that of their content")
    func shortHistoriesShrink() {
        #expect(Self.height([]) == 86 + 150)
        #expect(Self.height([46, 46, 64]) == 86 + 156 + 8)
    }

    // MARK: - Rows in view

    @Test("the rows in view follow the scroll position, whatever mix of heights is above them")
    func rowsInView() {
        let rows = [false, true, false, true, false].map { PickerRow(kindName: "image", hasPreview: $0) }
        let layout = PaletteMetrics.standard.layout(of: rows)
        #expect(layout.heights == [46, 64, 46, 64, 46])
        #expect(layout.tops == [6, 52, 116, 162, 226])
        #expect(layout.rowsInView(offset: 0, height: 110) == 0..<2)
        #expect(layout.rowsInView(offset: 6, height: 46) == 0..<1)
        #expect(layout.rowsInView(offset: 52, height: 64) == 1..<2)
        #expect(layout.rowsInView(offset: 100, height: 100) == 1..<4)
        #expect(layout.rowsInView(offset: 200, height: 400) == 3..<5)
        #expect(PaletteMetrics.standard.layout(of: []).rowsInView(offset: 0, height: 400).isEmpty)
    }

    /// Compared with laying out, not with a clock: a scan of every row costs
    /// about as much as a layout, so a hundred of them could not come in under one.
    @Test("a hundred scroll events cost less than laying a long list out once")
    func scrollingIsNotLinear() throws {
        let heights = [Int32](repeating: 46, count: 100_000)
        let clock = ContinuousClock()
        let layingOut = clock.measure { _ = PickerRowLayout(heights: heights, padding: 6) }
        let layout = PickerRowLayout(heights: heights, padding: 6)
        let scrolling = (0..<3).map { _ in
            clock.measure {
                for step in 0..<100 { _ = layout.rowsInView(offset: Double(step * 40_000), height: 400) }
            }
        }
        #expect(try #require(scrolling.min()) < layingOut)
    }

    // MARK: - Placement

    @Test("On the Deck the panel hangs 18% down, centred across")
    func deckPlacementMatchesTheMac() {
        let frame = PaletteMetrics.standard.frame(
            wantedHeight: 300, outputWidth: 1280, outputHeight: Self.deckHeight)
        #expect(frame == PaletteFrame(x: 310, y: 144, width: PaletteMetrics.standard.width, height: 300))
    }

    @Test("The top edge stays put while a query shrinks the list")
    func theTopDoesNotMoveWithTheContent() {
        // The search field sits at the top of the panel, so a top that moved
        // with the height would slide the field out from under the caret on
        // every keystroke that narrows the list.
        let full = PaletteMetrics.standard.frame(
            wantedHeight: 520, outputWidth: 1280, outputHeight: Self.deckHeight)
        let narrowed = PaletteMetrics.standard.frame(
            wantedHeight: 180, outputWidth: 1280, outputHeight: Self.deckHeight)
        #expect(full.y == narrowed.y)
    }

    @Test("A long history never runs off the bottom of the screen")
    func theTallestPanelFits() {
        for height: Int32 in [300, 600, 800, 1080, 2160] {
            let frame = PaletteMetrics.standard.frame(
                wantedHeight: 10_000, outputWidth: 1920, outputHeight: height)
            #expect(frame.y >= 0)
            #expect(frame.y + frame.height <= height)
        }
    }

    @Test("A Deck docked to a 4K screen places against the big screen")
    func aDockedDeckUsesTheScreenItOpensOn() {
        let frame = PaletteMetrics.standard.frame(wantedHeight: 400, outputWidth: 3840, outputHeight: 2160)
        #expect(frame == PaletteFrame(x: 1590, y: 388, width: PaletteMetrics.standard.width, height: 400))
    }

    @Test("A screen narrower than the panel gets a panel as wide as the screen")
    func narrowScreensClampTheWidth() {
        let frame = PaletteMetrics.standard.frame(
            wantedHeight: 300, outputWidth: 480, outputHeight: Self.deckHeight)
        #expect(frame.x == 0)
        #expect(frame.width == 480)
    }

    @Test("An output not yet known places at the origin with the Mac's limits")
    func unknownOutputPlacesAtTheOrigin() {
        let metrics = PaletteMetrics.standard
        let frame = metrics.frame(wantedHeight: 10_000, outputWidth: 0, outputHeight: 0)
        #expect(frame == PaletteFrame(x: 0, y: 0, width: metrics.width, height: metrics.maximumHeight))
    }

    @Test("A near-empty list still gets the minimum height")
    func placementRespectsTheMinimum() {
        let frame = PaletteMetrics.standard.frame(
            wantedHeight: 20, outputWidth: 1280, outputHeight: Self.deckHeight)
        #expect(frame.height == PaletteMetrics.standard.minimumHeight)
    }

    @Test("A panel that measures smaller than its frame keeps the frame")
    func fitLeavesARoomyFrameAlone() {
        let frame = PaletteMetrics.standard.frame(
            wantedHeight: 300, outputWidth: 1280, outputHeight: Self.deckHeight)
        let fitted = PaletteMetrics.fit(
            frame, minimumWidth: 400, minimumHeight: 120, outputWidth: 1280, outputHeight: Self.deckHeight)
        #expect(fitted == frame)
    }

    @Test("A panel wider than a narrow output grows to its minimum and starts at the left")
    func fitGrowsPastANarrowOutput() {
        let frame = PaletteMetrics.standard.frame(
            wantedHeight: 300, outputWidth: 480, outputHeight: Self.deckHeight)
        let fitted = PaletteMetrics.fit(
            frame, minimumWidth: 560, minimumHeight: 120, outputWidth: 480, outputHeight: Self.deckHeight)
        #expect(fitted.width == 560)
        #expect(fitted.x == 0)
    }

    @Test("A panel taller than the cap moves up rather than off the bottom")
    func fitKeepsATallPanelOnScreen() {
        let frame = PaletteMetrics.standard.frame(wantedHeight: 10_000, outputWidth: 1280, outputHeight: 300)
        let fitted = PaletteMetrics.fit(
            frame, minimumWidth: 400, minimumHeight: 280, outputWidth: 1280, outputHeight: 300)
        #expect(fitted.height == 280)
        #expect(fitted.y + fitted.height <= 300)
    }
}
