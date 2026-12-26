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
    /// - Parameter selector: The history entry to copy.
    /// - Returns: Whether that entry reached the clipboard.
    public func copy(_ selector: ClipSelector) async -> ActionDocument {
        await copy(selector, style: .rich)
    }

    /// Prepares one entry in the requested paste style.
    /// - Parameters:
    ///   - selector: The history entry to copy.
    ///   - style: The requested representation style.
    /// - Returns: Whether that entry reached the clipboard.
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
        let foreignChangeCount = clipboard?.session.foreignChangeCount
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
        return await write(
            targets,
            as: plan.replacesRow ? .handoff : .copy,
            for: entry,
            pick: pick,
            foreignChangeCount: foreignChangeCount)
    }

    /// Writes a prepared entry to the clipboard, unless the session went away
    /// or a newer entry was picked while it was being prepared.
    /// - Parameters:
    ///   - targets: The prepared clipboard representations.
    ///   - write: Whether the write should be captured.
    ///   - entry: The selected history entry.
    ///   - pick: The generation that must still be current.
    ///   - foreignChangeCount: Ownership observed before preparation began.
    /// - Returns: Whether the selection was written, or why it was refused.
    private func write(
        _ targets: [String: Data],
        as write: SelectionWrite,
        for entry: SQLiteHistoryStore.ClipListing,
        pick: Int,
        foreignChangeCount: Int?
    ) async -> ActionDocument {
        guard clipboard != nil else {
            return .refused(
                """
                The clipboard for this session went away while that entry was \
                being read, so nothing was copied. Try again.
                """,
                subject: entry.contentHash
            )
        }
        guard await setSelection(targets, as: write, pick: pick, foreignChangeCount: foreignChangeCount)
        else {
            return .refused(
                "another copy or pick was made while that entry was being prepared, so it was not copied",
                subject: entry.contentHash
            )
        }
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
