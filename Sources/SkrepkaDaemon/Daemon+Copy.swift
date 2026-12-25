import Foundation
import Logging
import SkrepkaCore
import SkrepkaIPC
import SkrepkaLinuxPlatform
import SkrepkaSync

// Putting one history entry on the clipboard — `skrepka copy` and the picker's
// `CopyAs`. Split from `Daemon+Documents.swift` at the 300-line ceiling.
extension Daemon {
    /// Puts one entry on the clipboard.
    public func copy(_ selector: ClipSelector) async -> ActionDocument {
        await copy(selector, style: .rich)
    }

    func copy(_ selector: ClipSelector, style: PasteStyle) async -> ActionDocument {
        guard clipboard != nil else {
            return .refused(
                """
                There is no clipboard to write to in this session. \
                Run `skrepka doctor` to see what this session offers.
                """
            )
        }
        latestPick += 1
        let pick = latestPick
        let entry: SQLiteHistoryStore.ClipListing
        let row: PastePlan.Row
        switch await storedRow(selector) {
        case .refused(let answer): return answer
        case .found(let found, let stored):
            entry = found
            row = stored
        }
        let plan = await pastePlan(for: row, style: style)
        guard let plan, case let targets = LinuxClipboardWriter.targets(for: plan), !targets.isEmpty else {
            return .refused(
                style == .plainText
                    ? "that entry has no text to copy as plain text"
                    : "nothing in that entry can be written to a Linux clipboard",
                subject: entry.contentHash
            )
        }
        // `.copy`, unlike a live push's `.handoff`: a copy the user asked for
        // is a copy, and hoisting it back to the top of the history is what
        // every clipboard manager does. Not for a file row from another
        // device, though: what is written is files in this machine's cache,
        // or their names, and captured back it would be a second row pointing
        // into a cache that is swept when the first one goes. Nor for a link
        // or formatted text written as text alone, which would capture back
        // as a text row.
        return await write(targets, as: plan.replacesRow ? .handoff : .copy, for: entry, pick: pick)
    }

    /// Writes a prepared entry to the clipboard, unless the session went away
    /// or a newer entry was picked while it was being prepared.
    private func write(
        _ targets: [String: Data],
        as write: SelectionWrite,
        for entry: SQLiteHistoryStore.ClipListing,
        pick: Int
    ) async -> ActionDocument {
        // Re-bound here rather than relied on from the guard at the top: the
        // reads above are suspension points, and `performStop()` clears
        // `clipboard` between them. The optional chain this replaces wrote
        // nothing in that case and still answered `.succeeded`, so `skrepka
        // copy` printed "Copied." over an unchanged clipboard.
        guard let clipboard else {
            return .refused(
                """
                The clipboard for this session went away while that entry was \
                being read, so nothing was copied. Try again.
                """,
                subject: entry.contentHash
            )
        }
        guard pick == latestPick else {
            return .refused(
                "another entry was picked while that one was being prepared, so it was not copied",
                subject: entry.contentHash
            )
        }
        await clipboard.session.setSelection(targets, as: write)
        return .succeeded(Self.copiedDetail(entry), subject: entry.contentHash)
    }

    private enum StoredRow {
        case found(SQLiteHistoryStore.ClipListing, PastePlan.Row)
        case refused(ActionDocument)
    }

    /// The entry a selector names and the row to paste for it.
    private func storedRow(_ selector: ClipSelector) async -> StoredRow {
        let listing: [SQLiteHistoryStore.ClipListing]
        do {
            listing = try await self.listing(for: selector)
        } catch {
            // Surfaced rather than discarded: an empty listing here reads as
            // "there is nothing in the history yet", which is the one thing
            // this failure is not.
            return .refused(.refused("could not read the history: \(error)"))
        }
        guard let entry = Self.resolve(selector, in: listing) else {
            return .refused(.refused(Self.notFound(selector, count: listing.count)))
        }
        guard let contents = await store.contents(for: entry.summary.id) else {
            return .refused(
                .refused("that entry holds no bytes on this device yet", subject: entry.contentHash))
        }
        let local = await localDeviceHex(ifAnyOf: [entry])
        let row = PastePlan.Row(
            kind: entry.summary.kind,
            contents: contents,
            text: entry.summary.text,
            contentHash: entry.contentHash,
            isForeign: entry.isForeign(to: local)
        )
        return .found(entry, row)
    }

    /// The entries to ``resolve(_:in:)`` a selector in: all of them for a
    /// position, and only those a hash names for a hash.
    func listing(for selector: ClipSelector) async throws -> [SQLiteHistoryStore.ClipListing] {
        switch selector {
        case .position: try await store.listing()
        case .hash(let prefix): try await store.listing(hashPrefix: prefix)
        }
    }

    static func resolve(
        _ selector: ClipSelector,
        in listing: [SQLiteHistoryStore.ClipListing]
    ) -> SQLiteHistoryStore.ClipListing? {
        switch selector {
        case .position(let index):
            guard index >= 1, index <= listing.count else { return nil }
            return listing[index - 1]
        case .hash(let prefix):
            let matches = listing.filter { $0.contentHash.hasPrefix(prefix) }
            // Exactly one, or nothing. A prefix that collides names unrelated
            // content and picking either pastes something nobody asked for.
            return matches.count == 1 ? matches.first : nil
        }
    }

    static func notFound(_ selector: ClipSelector, count: Int) -> String {
        switch selector {
        case .position(let index):
            count == 0
                ? "there is nothing in the history yet"
                : "there is no entry \(index) — the history holds \(count)"
        case .hash(let prefix):
            "no single entry starts with \"\(prefix)\""
        }
    }

    /// Reads through the same masking and stripping the listing does: this
    /// string is printed straight into the terminal that asked for the copy.
    private static func copiedDetail(_ entry: SQLiteHistoryStore.ClipListing) -> String {
        "copied \(SafeText.oneLine(entry.summary.previewText, limit: 60))"
    }
}
