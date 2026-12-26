import Foundation
import Logging
import SkrepkaCore
import SkrepkaIPC
import SkrepkaRules
import SkrepkaSync

extension Daemon {
    /// The history, as a client sees it.
    ///
    /// The total is always the whole count, so a menu can say "showing 20 of
    /// 400" without a second call. `HistoryDocument` has no error field and the
    /// interface's `History` method does not throw, so a failed read, logged by
    /// ``readHistoryListing(for:)``, answers as empty.
    ///
    /// - Parameter limit: The most entries to include; 0 is every entry.
    /// - Returns: The document, empty when the history cannot be read.
    public func historyDocument(limit: UInt32) async -> HistoryDocument {
        guard let listing = await readHistoryListing() else { return HistoryDocument(clips: [], total: 0) }
        let local = await localDeviceHex(ifAnyOf: listing)
        let fileLimit = settings.fileSync.maximumBytes
        let shown = limit == 0 ? listing : Array(listing.prefix(Int(limit)))
        let clips = shown.map { Self.clipDocument($0, localDeviceHex: local, fileLimit: fileLimit) }
        return HistoryDocument(clips: clips, total: listing.count)
    }

    /// One entry as clients read it.
    ///
    /// - Parameters:
    ///   - listing: The entry.
    ///   - localDeviceHex: This device's ID, to tell its entries from a peer's.
    ///   - fileLimit: The largest file copy this device fetches, in bytes.
    /// - Returns: The document.
    static func clipDocument(
        _ listing: SQLiteHistoryStore.ClipListing,
        localDeviceHex: String? = nil,
        fileLimit: Int = FileSyncLimit.ceiling
    ) -> ClipDocument {
        let summary = listing.summary
        return ClipDocument(
            contentHash: listing.contentHash,
            // `previewText` rather than `text`: it is what masks a concealed
            // entry, and the macOS picker's licence to list one does not extend
            // to printing a password manager's clip into a terminal and its
            // scrollback. Flattened and bounded here rather than in each
            // client, so a GNOME menu and `skrepka list` render the same string
            // and neither can be made to run an escape sequence.
            preview: SafeText.oneLine(listing.summary.previewText),
            kind: summary.kind.rawValue,
            isPinned: summary.isPinned,
            createdAt: summary.createdAt,
            byteCount: summary.byteCount,
            // Canonical media types, not the store's pasteboard identifiers: a
            // client outside this process has no business knowing that a Linux
            // store indexes by macOS type identifiers, which is an artefact of
            // one mapping table rather than a fact about the clipboard.
            representations: listing.representationTypes
                .compactMap(RepresentationKeyMap.canonical(forUTI:))
                .sorted(),
            lineCount: summary.isConcealed || summary.kind.isFileSystemEntry || summary.kind == .image
                ? nil : summary.lineCount,
            imageWidth: summary.imageSize?.width,
            imageHeight: summary.imageSize?.height,
            fileCount: summary.fileCount > 0 ? summary.fileCount : nil,
            isConcealed: summary.isConcealed,
            hasPreview: !summary.isConcealed
                && Self.hasPicture(
                    listing, isForeign: listing.isForeign(to: localDeviceHex)),
            filesStatus: Self.filesStatus(listing, localDeviceHex: localDeviceHex, fileLimit: fileLimit),
            firstFileName: summary.fileCount > 1 && !summary.isConcealed
                ? SafeText.oneLine(String(summary.text.prefix { !$0.isNewline })) : nil
        )
    }

    /// Whether ``Daemon/preview(_:maxBytes:)`` has a picture for the row: one
    /// held as itself, the one file of an image-file row's bundle, or — for a
    /// row copied on this device — the file on disk the row names.
    ///
    /// The store marks a row `imageFile` only when a picture's header was
    /// seen, in the bundle or at the head of the file, so the kind is the
    /// evidence. A foreign row without its bundle has nothing: its path names
    /// a file on the other machine.
    static func hasPicture(_ listing: SQLiteHistoryStore.ClipListing, isForeign: Bool) -> Bool {
        if pictureMediaType(in: listing.localRepresentationTypes) != nil { return true }
        guard listing.summary.kind == .imageFile else { return false }
        return !isForeign || listing.localRepresentationTypes.contains(FileBundle.storageType)
    }

    /// Whether a file row from another device brought its files, as the
    /// document spells it. Nil for anything else.
    static func filesStatus(
        _ listing: SQLiteHistoryStore.ClipListing,
        localDeviceHex: String?,
        fileLimit: Int = FileSyncLimit.ceiling
    ) -> String? {
        let status = SyncedFilesStatus.of(
            kind: listing.summary.kind,
            isForeign: listing.isForeign(to: localDeviceHex),
            offeredTypes: Set(listing.representationTypes),
            heldTypes: Set(listing.localRepresentationTypes),
            offeredBundleBytes: listing.fileBundleBytes,
            fileLimit: fileLimit
        )
        return switch status {
        case .synced: ClipDocument.FilesStatusName.synced
        case .pending: ClipDocument.FilesStatusName.pending
        case .notSynced: ClipDocument.FilesStatusName.notSynced
        case .overLimit: ClipDocument.FilesStatusName.overLimit
        case nil: nil
        }
    }

    /// The image kinds a GTK client can display directly, in the preference
    /// order its preview request follows. The map keeps this boundary in media
    /// types rather than leaking the store's UTI keys onto D-Bus.
    static let previewMediaTypes = PictureFormat.allCases.map(\.mediaType)

    static func pictureMediaType(in representationTypes: [String]) -> String? {
        let canonical = Set(representationTypes.compactMap(RepresentationKeyMap.canonical(forUTI:)))
        return previewMediaTypes.first(where: canonical.contains)
    }

    // MARK: - Peers

    /// Every paired device, then every other one in sight, each group by name
    /// so that the list does not reorder itself as links change state.
    public func peersDocument() async -> PeersDocument {
        let state = await session.state
        return PeersDocument(
            localDeviceID: state.deviceID?.hex ?? "",
            localFingerprint: state.deviceID?.fingerprint ?? "",
            localName: displayName,
            peers: state.peers.map(Self.document).sorted {
                ($0.isPaired ? 0 : 1, $0.name ?? $0.fingerprint)
                    < ($1.isPaired ? 0 : 1, $1.name ?? $1.fingerprint)
            },
            pairingPort: state.window.map { UInt16($0.port) },
            pairingRequests: Self.waitingRequests(in: state).map(Self.document)
        )
    }

    static func document(_ peer: SyncPeer) -> PeerDocument {
        let isPaired = peer.paired != nil
        return PeerDocument(
            deviceID: peer.id.hex,
            fingerprint: peer.id.fingerprint,
            name: PeerLabels.name(of: peer),
            platform: peer.platform.rawValue,
            isPaired: isPaired,
            isSighted: peer.sighting != nil,
            isAcceptingPairing: peer.sighting?.advertisement.isAcceptingPairing ?? false,
            link: isPaired ? peer.activity.linkStatus : .idle,
            linkState: isPaired ? linkState(peer.activity.link) : "not paired",
            // Live push to a device that is not paired is not a setting, it is
            // impossible: off, with no choice and no default to explain.
            livePush: isPaired && peer.livePush.isOn,
            lastSyncedAt: peer.activity.lastSyncedAt,
            livePushChoice: isPaired ? peer.livePush.choice.rawValue : nil,
            livePushDefault: isPaired ? peer.livePush.reason.rawValue : nil
        )
    }

    /// A link's last event as ``SkrepkaIPC/PeerDocument/linkState`` spells it.
    ///
    /// For clients from before version 8, and the one place a failure this build
    /// has no name for is spelled out — in words a peer can influence, so they
    /// are sanitised as a name is.
    /// - Parameter event: The most recent link report, if any.
    /// - Returns: The status spelling for clients predating version 8.
    static func linkState(_ event: LinkEvent?) -> String {
        switch event {
        case nil: "idle"
        case .connecting: "connecting"
        case .connected: "connected"
        case .synced(let learned): learned > 0 ? "synced, learned \(learned)" : "synced"
        case .pushed: "pushed"
        case .failed(let error):
            switch LinkFailure(error) {
            case .other: "failed: \(SafeText.oneLine(String(describing: error), limit: SafeText.nameLimit))"
            case let failure: "failed: \(failure.sentence)"
            }
        }
    }

    /// Exchanges indexes with every live peer now rather than on the timer.
    public func syncNow() async -> ActionDocument {
        let asked = await session.resync()
        guard asked > 0 else { return .refused("no peers are paired with this device") }
        return .succeeded("asked \(asked) peer\(asked == 1 ? "" : "s") to sync")
    }
}
