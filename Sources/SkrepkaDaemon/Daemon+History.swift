import Foundation
import Logging
import SkrepkaCore
import SkrepkaIPC
import SkrepkaSync

extension Daemon {
    /// Searches full stored text, preserving the scorer's ranking rather than
    /// re-ranking the flattened previews a client happens to display.
    public func searchDocument(query: String, limit: UInt32) async -> HistoryDocument {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return await historyDocument(limit: limit)
        }
        guard let listing = await readHistoryListing() else {
            return HistoryDocument(clips: [], total: 0)
        }
        let byID = Dictionary(listing.map { ($0.summary.id, $0) }) { first, _ in first }
        let matched = Matcher().filter(listing.map(\.summary), query: query)
        let local = await localDeviceHex(ifAnyOf: listing)
        let fileLimit = settings.fileSync.maximumBytes
        let shown = limit == 0 ? matched : Array(matched.prefix(Int(limit)))
        let clips = shown.compactMap { byID[$0.id] }.map {
            Self.clipDocument($0, localDeviceHex: local, fileLimit: fileLimit)
        }
        return HistoryDocument(clips: clips, total: matched.count)
    }

    /// Copies one entry in the style a client asked for.
    public func copyAs(_ selector: ClipSelector, style: CopyStyle) async -> ActionDocument {
        await copy(selector, style: style == .plain ? .plainText : .rich)
    }

    /// Pins or unpins an entry only when its state differs, so an idempotent
    /// command does not create a newer sync register write for the same value.
    /// - Parameters:
    ///   - selector: The clip to resolve.
    ///   - pinned: The required pin value.
    /// - Returns: The action result and resolved clip identity.
    public func setPinned(_ selector: ClipSelector, pinned: Bool) async -> ActionDocument {
        guard let listing = await readHistoryListing(for: selector) else {
            return .refused("could not read the history")
        }
        guard let entry = Self.resolve(selector, in: listing) else {
            return .refused(Self.notFound(selector, count: listing.count))
        }
        do {
            try await store.setPinned(entry.summary.id, to: pinned)
        } catch {
            return .refused("could not pin: \(error)")
        }
        return .succeeded(pinned ? "pinned" : "unpinned", subject: entry.contentHash)
    }

    /// Deletes one resolved entry; the store writes its sync tombstone with it.
    /// - Parameter selector: The clip to resolve and remove.
    /// - Returns: The action result and removed clip identity.
    public func delete(_ selector: ClipSelector) async -> ActionDocument {
        guard let listing = await readHistoryListing(for: selector) else {
            return .refused("could not read the history")
        }
        guard let entry = Self.resolve(selector, in: listing) else {
            return .refused(Self.notFound(selector, count: listing.count))
        }
        do {
            try await store.deleteChecked(entry.summary.id)
        } catch {
            return .refused("could not delete: \(error)")
        }
        return .succeeded("deleted", subject: entry.contentHash)
    }

    /// Clears the requested subset and reports the rows SQLite removed.
    /// - Parameter keepingPinned: Whether pinned entries survive.
    /// - Returns: The result and number of removed entries.
    public func clear(keepingPinned: Bool) async -> ActionDocument {
        let count: Int
        do {
            count = try await store.clearChecked(keepingPinned: keepingPinned)
        } catch {
            return .refused("could not clear: \(error)")
        }
        return .succeeded("cleared \(count) entr\(count == 1 ? "y" : "ies")")
    }

    /// Returns one entry's picture, capped before base64 expands it onto the
    /// session bus. A peer-only index has no payload and answers unavailable.
    ///
    /// Bytes the entry holds come first — a picture stored as itself, or the
    /// one file of its bundle, which is the copy as it was. Only a picture file
    /// copied on this device with neither is read off disk, now.
    public func preview(_ selector: ClipSelector, maxBytes: UInt32) async -> PreviewDocument {
        await preview(selector, layer: nil, maxBytes: maxBytes)
    }

    /// Returns a picture layer for the entry identified by `selector` or an
    /// unavailable document. The zero-based `index` follows the copied selection
    /// for local entries and the held bundle for foreign entries. Bundle positions
    /// can differ because folders and unreadable files are omitted.
    /// `maxBytes` uses the ordinary preview cap.
    public func previewLayer(
        _ selector: ClipSelector,
        index: UInt32,
        maxBytes: UInt32
    ) async -> PreviewDocument {
        await preview(selector, layer: Int(index), maxBytes: maxBytes)
    }

    /// Resolves `selector` and applies `maxBytes` to an entry preview or its requested `layer`.
    private func preview(_ selector: ClipSelector, layer: Int?, maxBytes: UInt32) async -> PreviewDocument {
        guard let listing = await readHistoryListing(for: selector) else {
            return .unavailable("could not read the history", contentHash: selector.wireValue)
        }
        guard let entry = Self.resolve(selector, in: listing) else {
            return .unavailable(
                Self.notFound(selector, count: listing.count), contentHash: selector.wireValue)
        }
        guard !entry.summary.isConcealed else {
            return .unavailable("that entry is concealed", contentHash: entry.contentHash)
        }
        if let layer, !(0..<FileSelection.maximumStackedIcons).contains(layer) {
            return .unavailable("that file is outside the preview stack", contentHash: entry.contentHash)
        }
        guard let contents = await store.contents(for: entry.summary.id) else {
            return .unavailable("that entry has no bytes on this device yet", contentHash: entry.contentHash)
        }
        let limit = Int(
            min(
                maxBytes == 0 ? UInt32(PreviewDocument.defaultByteLimit) : maxBytes,
                UInt32(PreviewDocument.defaultByteLimit)))
        if let layer {
            return await previewLayer(entry, contents: contents, index: layer, limit: limit)
        }
        guard let picture = Self.heldPicture(in: contents.payload.representations) else {
            return await previewFromDisk(entry, fileURLs: contents.fileURLs, limit: limit)
        }
        return Self.previewDocument(picture, hash: entry.contentHash, limit: limit)
    }

    /// Looks up `index` in the `entry`'s held `contents` and returns a picture
    /// within `limit` bytes. Local layers use their stored paths, and remote
    /// layers index the held bundle, which omits folders and unreadable files.
    private func previewLayer(
        _ entry: SQLiteHistoryStore.ClipListing,
        contents: ClipContents,
        index: Int,
        limit: Int
    ) async -> PreviewDocument {
        let hash = entry.contentHash
        guard entry.summary.kind.isFileSystemEntry else {
            return .unavailable("that entry has no files to preview", contentHash: hash)
        }
        let local = await localDeviceHex(ifAnyOf: [entry])
        if entry.isForeign(to: local) {
            guard
                let picture = ImageFileProbe.bundledPicture(
                    at: index, in: contents.payload.representations)
            else { return .unavailable("that file has no picture to preview", contentHash: hash) }
            return Self.previewDocument(
                (picture.header.format.mediaType, picture.bytes), hash: hash, limit: limit)
        }
        guard contents.fileURLs.indices.contains(index) else {
            return .unavailable("that file is unavailable on this device", contentHash: hash)
        }
        return await Self.previewFile(at: contents.fileURLs[index], hash: hash, limit: limit)
    }

    /// Returns `picture` for `hash`, reporting its size if it exceeds `limit`.
    private static func previewDocument(
        _ picture: (mediaType: String, bytes: Data), hash: String, limit: Int
    ) -> PreviewDocument {
        guard picture.bytes.count <= limit else {
            return .unavailable(
                "too large to preview", contentHash: hash, byteCount: picture.bytes.count)
        }
        return .picture(picture.bytes, mediaType: picture.mediaType, contentHash: hash)
    }

    /// The picture file a row copied here names, read when the row is drawn —
    /// what a copy with no bundle previews from, since the daemon keeps no
    /// thumbnail and the file-size limit may have kept no bytes.
    ///
    /// Never a row from another device: its path is one on the machine that
    /// made the copy, and whatever this one keeps there is not that picture.
    private func previewFromDisk(
        _ entry: SQLiteHistoryStore.ClipListing,
        fileURLs: [URL],
        limit: Int
    ) async -> PreviewDocument {
        let hash = entry.contentHash
        let local = await localDeviceHex(ifAnyOf: [entry])
        guard entry.summary.kind == .imageFile, fileURLs.count == 1, let url = fileURLs.first,
            !entry.isForeign(to: local)
        else { return .unavailable("that entry has no picture to preview", contentHash: hash) }
        return await Self.previewFile(at: url, hash: hash, limit: limit)
    }

    /// Reads the local `url` up to `limit` bytes and returns a preview for `hash`.
    private static func previewFile(at url: URL, hash: String, limit: Int) async -> PreviewDocument {
        switch await ImageFileProbe.picture(atFileURL: url, limit: limit) {
        case .picture(let format, let bytes):
            return .picture(bytes, mediaType: format.mediaType, contentHash: hash)
        case .tooLarge:
            return .unavailable("too large to preview", contentHash: hash)
        case .unavailable:
            return .unavailable("the copied picture is gone or can no longer be read", contentHash: hash)
        }
    }

    /// Reads the entries a selector may name, logging a failure.
    ///
    /// - Parameter selector: What is being looked up; nil reads the whole history.
    /// - Returns: The entries, or nil when the history could not be read.
    func readHistoryListing(
        for selector: ClipSelector? = nil
    ) async -> [SQLiteHistoryStore.ClipListing]? {
        do {
            guard let selector else { return try await store.listing() }
            return try await listing(for: selector)
        } catch {
            logger.error(
                "could not read the history for a client",
                metadata: [
                    "error": .string(String(describing: error))
                ])
            return nil
        }
    }

    /// A picture the entry holds itself: stored as a picture, or failing that
    /// the one file of its bundle, in any format a GTK client draws.
    private static func heldPicture(in representations: [String: Data]) -> (mediaType: String, bytes: Data)? {
        if let picture = picture(in: representations) { return picture }
        return ImageFileProbe.bundledPicture(in: representations).map {
            ($0.header.format.mediaType, $0.bytes)
        }
    }

    private static func picture(in representations: [String: Data]) -> (mediaType: String, bytes: Data)? {
        for mediaType in previewMediaTypes {
            guard
                let type = representations.keys.first(where: {
                    RepresentationKeyMap.canonical(forUTI: $0) == mediaType
                }), let bytes = representations[type]
            else { continue }
            return (mediaType, bytes)
        }
        return nil
    }
}
