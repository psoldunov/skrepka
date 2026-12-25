import Foundation
import SkrepkaSync

#if canImport(os)
    import os
#else
    import Logging
#endif

/// What a row another device recorded may say about files on this one.
///
/// A file copy's `public.file-url` is a path on the machine that made the copy.
/// Believed here it names nothing, or whatever happens to live at that path on
/// this machine. ``PastePlan`` decides what such a row pastes as instead.
public enum ForeignFileGuard {
    /// The picture a row's bundle holds, when it holds exactly one file and
    /// that file is a picture — what lets a synced image file show and paste
    /// as an image.
    public static func picture(in representations: [String: Data]) -> (type: ImageSignature, bytes: Data)? {
        bundle(in: representations)?.singleImage
    }

    /// Drops what points at a file on the machine that recorded a row: the
    /// file URL, and a `public.url` whose scheme is `file`.
    ///
    /// A peer can attach a file URL to a row of any kind.
    ///
    /// - Parameter representations: bytes another device sent, keyed by local type.
    /// - Returns: the same representations without file references.
    public static func withoutFileReferences(_ representations: [String: Data]) -> [String: Data] {
        representations.filter { type, bytes in
            type != PasteboardType.fileURL && !(type == PasteboardType.url && namesFile(bytes))
        }
    }

    /// Whether a stored row may have come from a peer whatever origin it names.
    ///
    /// A row made from a peer's offer always records who set its pin and never a
    /// file list. A local capture records no pin author until it is pinned, so a
    /// pinned local row without a file list also matches: the safe side.
    ///
    /// - Parameters:
    ///   - pinnedBy: the stored author of the row's pin.
    ///   - fileURLStrings: the stored file list.
    /// - Returns: true when the row's file references must not be trusted.
    public static func mayBeLearned(pinnedBy: String?, fileURLStrings: [String]?) -> Bool {
        pinnedBy != nil && fileURLStrings == nil
    }

    /// Whether a URL representation points into a filesystem.
    ///
    /// - Parameter bytes: the representation's UTF-8 URL.
    /// - Returns: true for the `file` scheme in any case.
    private static func namesFile(_ bytes: Data) -> Bool {
        String(bytes: bytes, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .hasPrefix("file:") == true
    }

    /// The row's bundle, or nil when it has none or it will not decode — which
    /// is the same answer: a peer is authenticated, not trusted, and its bytes
    /// are its claim.
    static func bundle(in representations: [String: Data]) -> FileBundle? {
        guard let encoded = representations[FileBundle.storageType] else { return nil }
        do {
            return try FileBundle(encoded: encoded)
        } catch {
            SkrepkaLog.sync.error("Ignored a file bundle that would not decode: \(String(describing: error))")
            return nil
        }
    }

    /// `representations` with the bundled picture's bytes added under their
    /// own type, for a thumbnail renderer that reads pictures by type. A type
    /// already held is left as it is.
    public static func withBundledPicture(_ representations: [String: Data]) -> [String: Data] {
        guard let picture = picture(in: representations) else { return representations }
        return representations.merging([picture.type.storageType: picture.bytes]) { held, _ in held }
    }

    /// The names in a file-URL representation, one per line — a Mac sends one
    /// URL, a Linux peer a `text/uri-list` of several — or nil when it names
    /// none.
    static func names(from fileURLData: Data?) -> String? {
        guard let fileURLData, let list = String(data: fileURLData, encoding: .utf8) else { return nil }
        let names =
            list
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .compactMap { URL(string: $0)?.lastPathComponent }
            .filter { !$0.isEmpty && $0 != "/" }
        return names.isEmpty ? nil : names.joined(separator: "\n")
    }
}
