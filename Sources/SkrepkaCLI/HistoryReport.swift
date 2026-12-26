import Foundation
import SkrepkaIPC

/// `skrepka list`, rendered for a person.
///
/// The numbering is the point: the number in the left column is what
/// `skrepka copy` takes, so the two commands are one workflow rather than two.
/// It is one-based for the same reason ``ClipSelector/position(_:)`` is — it is
/// the number the person read off the screen.
public enum HistoryReport {
    /// The time zone is a parameter rather than `.current` read inside, so a
    /// test can render a fixed document into fixed text. Callers pass nothing
    /// and get the machine's own zone.
    public static func text(_ document: HistoryDocument, timeZone: TimeZone = .current) -> String {
        guard !document.clips.isEmpty else {
            return "No clipboard history yet."
        }
        let kindWidth = document.clips.map(\.kind.count).reduce(minimumKindWidth, max)
        var lines = document.clips.enumerated().map { index, clip in
            line(index: index + 1, clip: clip, kindWidth: kindWidth, timeZone: timeZone)
        }
        if document.clips.count < document.total {
            lines.append("")
            lines.append("Showing \(document.clips.count) of \(document.total).")
        }
        return lines.joined(separator: "\n")
    }

    /// The kind column's narrowest width, that of `folder`.
    ///
    /// A wider kind in the listing widens the column, so the columns after it
    /// stay aligned. The width is measured from the document because this target
    /// does not link SkrepkaCore's list of kinds, and a newer daemon may send
    /// one this build has never heard of.
    static let minimumKindWidth = 6

    /// One entry's line in the listing.
    ///
    /// - Parameters:
    ///   - index: The one-based number `skrepka copy` takes.
    ///   - clip: The entry.
    ///   - kindWidth: The kind column's width.
    ///   - timeZone: The zone the copy time is shown in.
    /// - Returns: The line, without a newline.
    private static func line(index: Int, clip: ClipDocument, kindWidth: Int, timeZone: TimeZone) -> String {
        let number = String(index).leftPadded(to: 3)
        let pin = clip.isPinned ? "*" : " "
        let hash = String(clip.contentHash.prefix(8)).rightPadded(to: 8)
        let kind = clip.kind.rightPadded(to: kindWidth)
        let when = ReportStamp.text(clip.createdAt, in: timeZone)
        let size = clip.byteCount.map(Self.humanSize).map { " (\($0))" } ?? ""
        let files = Self.filesNote(clip.filesStatus)
        return "\(number) \(pin) \(hash)  \(kind)  \(when)  \(clip.preview)\(size)\(files)"
    }

    /// The pickers' words for a file row from another device whose files have
    /// not arrived, in brackets at the end of the line. Spelled here rather
    /// than taken from SkrepkaCore, which this target deliberately does not
    /// link.
    static func filesNote(_ status: String?) -> String {
        switch status {
        case ClipDocument.FilesStatusName.notSynced: " [contents not synced]"
        case ClipDocument.FilesStatusName.pending: " [contents not synced yet]"
        case ClipDocument.FilesStatusName.overLimit: " [contents over the sync size limit]"
        default: ""
        }
    }

    /// Round numbers rather than exact ones. Nobody acts on the difference
    /// between 1.4 and 1.42 megabytes, and a stable width keeps the column
    /// readable.
    static func humanSize(_ bytes: Int) -> String {
        let units = ["B", "KB", "MB", "GB"]
        var value = Double(bytes)
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        return unit == 0
            ? "\(bytes) B"
            : String(format: "%.1f %@", value, units[unit])
    }
}
