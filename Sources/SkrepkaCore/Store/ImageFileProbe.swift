import Foundation
import SkrepkaSync

#if canImport(os)
    import os
#else
    import Logging
#endif

/// Tells a copied picture from any other copied file without decoding it, and
/// reads the picture back when a row is drawn.
///
/// The Linux counterpart of `ImageFileThumbnail`, divided differently. The Mac
/// decodes once, at copy time, and stores the thumbnail it made. The Linux
/// daemon links no image decoder, so at copy time it records only what the
/// file's header says — that it is a picture, and its size — and the picture
/// itself is read when `skrepka-gui` asks to draw the row, which decodes it on
/// GdkPixbuf there and then. The Mac asks it one thing, ``arrivedPicture(in:)``, so a
/// picture a peer sends is told apart the same way on both.
public enum ImageFileProbe {
    /// A bundle's one file, and what its header says.
    public typealias BundledPicture = (header: PictureHeader, bytes: Data)

    /// What reading a row's picture came to.
    public enum Outcome: Sendable, Hashable {
        case picture(PictureFormat, Data)
        /// Larger than the limit asked for, by its size or by what was read.
        case tooLarge
        /// Gone, unreadable, not a regular file, or not a picture after all.
        case unavailable
    }

    /// Classifies a visible file selection and keeps its capture identity.
    ///
    /// For a lone picture, the bundle takes precedence over disk and its header
    /// provides dimensions. A selection of several files gets one shared kind
    /// and has no single picture size. An incomplete disk lookup keeps the
    /// kind already on the item. These blocking reads run off the caller's actor.
    @concurrent
    public static func refining(_ item: ClipItem) async -> ClipItem {
        await refining(item, deadline: FileSelection.deadline)
    }

    /// ``refining(_:)`` with `deadline` to look at a selection's files in.
    @concurrent
    static func refining(_ item: ClipItem, deadline: Duration) async -> ClipItem {
        guard item.kind == .file, !item.isConcealed, item.fileURLs.allSatisfy(\.isFileURL)
        else { return item }

        let kind: ClipKind?
        let header: PictureHeader?
        if item.fileURLs.count == 1, let bundle = bundle(in: item.payload.representations) {
            header = bundle.files.count == 1 ? bundle.files.first.flatMap { PictureHeader($0.bytes) } : nil
            kind = header == nil ? nil : .imageFile
        } else {
            kind = FileURLKind.kind(of: CopiedSelection.look(at: item.fileURLs, deadline: deadline))
            if item.fileURLs.count == 1, kind != .folder, let url = item.fileURLs.first {
                header = OpenedFile.head(url.resolvingSymlinksInPath(), length: PictureHeader.length)
                    .flatMap(PictureHeader.init)
            } else {
                header = nil
            }
        }
        let refined = header != nil ? .imageFile : (kind ?? item.kind)
        guard refined != item.kind else { return item }
        return ClipItem(
            id: item.id,
            kind: refined,
            text: item.text,
            payload: item.payload,
            sourceBundleID: item.sourceBundleID,
            createdAt: item.createdAt,
            isPinned: item.isPinned,
            isConcealed: item.isConcealed,
            imageSize: header?.displaySize ?? item.imageSize,
            fileURLs: item.fileURLs,
            contentHash: item.contentHash
        )
    }

    /// The one file a row's bundle holds, with what its header says, when that
    /// file is a picture.
    ///
    /// Any format ``PictureFormat`` knows, not only the three a clipboard can
    /// carry — which is where this differs from
    /// ``ForeignFileGuard/picture(in:)``, the rule for what *pastes* as a
    /// picture.
    public static func bundledPicture(in representations: [String: Data]) -> BundledPicture? {
        guard let bundle = bundle(in: representations), bundle.files.count == 1,
            let bytes = bundle.files.first?.bytes, let header = PictureHeader(bytes)
        else { return nil }
        return (header, bytes)
    }

    /// The size of the picture among bytes a peer sent, nil when there is none:
    /// a bundle's one file, or a picture sent as itself.
    static func arrivedPicture(in representations: [String: Data]) -> (width: Int?, height: Int?)? {
        let header =
            bundledPicture(in: representations)?.header
            ?? PasteboardType.imageReadOrder.lazy
            .compactMap { representations[$0].flatMap { PictureHeader($0) } }.first
        return header.map { ($0.displaySize?.width, $0.displaySize?.height) }
    }

    /// Returns the picture and its bytes at `index` in the bundle held by `representations`.
    public static func bundledPicture(
        at index: Int,
        in representations: [String: Data]
    ) -> BundledPicture? {
        guard let bundle = bundle(in: representations), bundle.files.indices.contains(index) else {
            return nil
        }
        let bytes = bundle.files[index].bytes
        guard let header = PictureHeader(bytes) else { return nil }
        return (header, bytes)
    }

    /// The picture at `url`, read whole when it is no larger than `limit` bytes.
    ///
    /// For a row copied on this device with no bundle to draw from — file
    /// sync switched off, or the file over its limit. Read when the row is
    /// drawn, not when it was copied, so a file edited since shows as it is
    /// now; a bundle, where there is one, is the copy as it was.
    ///
    /// Never call it with a path from another device's row. That path names
    /// something on the other machine, and whatever this one keeps there is
    /// not the picture that was copied.
    @concurrent
    public static func picture(atFileURL url: URL, limit: Int) async -> Outcome {
        guard url.isFileURL else { return .unavailable }
        switch OpenedFile.read(url.resolvingSymlinksInPath(), atMost: limit) {
        case .bytes(let bytes):
            guard let format = PictureFormat(sniffing: bytes) else { return .unavailable }
            return .picture(format, bytes)
        case .tooLarge:
            return .tooLarge
        case .notARegularFile:
            return .unavailable
        }
    }

    /// The row's bundle, or nil when it has none or it will not decode — the
    /// same answer here, since either way there is no file in it to judge.
    private static func bundle(in representations: [String: Data]) -> FileBundle? {
        guard let encoded = representations[FileBundle.storageType] else { return nil }
        do {
            return try FileBundle(encoded: encoded)
        } catch {
            SkrepkaLog.store.error(
                "Ignored a file bundle that would not decode: \(String(describing: error))")
            return nil
        }
    }
}
