import Foundation
import Logging
import SkrepkaCore
import SkrepkaIPC
import SkrepkaSync

extension Daemon {
    /// The history, as a client sees it.
    ///
    /// `limit` of 0 is every entry. The total is always the whole count, so a
    /// menu can say "showing 20 of 400" without a second call.
    public func historyDocument(limit: UInt32) async -> HistoryDocument {
        let listing: [SQLiteHistoryStore.ClipListing]
        do {
            listing = try await store.listing()
        } catch {
            // `HistoryDocument` has no error field and the interface's `History`
            // method does not throw, so an empty document is all this can
            // answer with. Logged so the failure exists somewhere: without it a
            // store that cannot be read is indistinguishable from an empty one,
            // in the one call a client makes most often.
            logger.error(
                "could not read the history for a client",
                metadata: ["error": .string(String(describing: error))]
            )
            return HistoryDocument(clips: [], total: 0)
        }
        let local = await localDeviceHex(ifAnyOf: listing)
        let fileLimit = settings.fileSync.maximumBytes
        let clips = listing.map { Self.clipDocument($0, localDeviceHex: local, fileLimit: fileLimit) }
        let limited = limit == 0 ? clips : Array(clips.prefix(Int(limit)))
        return HistoryDocument(clips: limited, total: clips.count)
    }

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
            filesStatus: Self.filesStatus(listing, localDeviceHex: localDeviceHex, fileLimit: fileLimit)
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
            pairingPort: state.window.map { UInt16($0.port) }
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
            linkState: isPaired ? linkState(peer.activity.link) : "not paired",
            // Live push to a device that is not paired is not a setting, it is
            // impossible: off, with no choice and no default to explain.
            livePush: isPaired && peer.livePush.isOn,
            lastSyncedAt: peer.activity.lastSyncedAt,
            livePushChoice: isPaired ? peer.livePush.choice.rawValue : nil,
            livePushDefault: isPaired ? wireName(peer.livePush.reason) : nil
        )
    }

    /// A link's last event as ``SkrepkaIPC/PeerDocument/linkState`` spells it.
    ///
    /// A failure is the one free text among them, worded by a TLS or protocol
    /// error a peer can influence, so it is sanitised as a name is.
    static func linkState(_ event: LinkEvent?) -> String {
        switch event {
        case nil: "idle"
        case .connecting: "connecting"
        case .connected: "connected"
        case .synced(let learned): learned > 0 ? "synced, learned \(learned)" : "synced"
        case .pushed: "pushed"
        case .failed(let error):
            "failed: " + SafeText.oneLine(DialFailure.linkReason(for: error), limit: SafeText.nameLimit)
        }
    }

    /// Exhaustive on purpose, so a new default is a compile error here rather
    /// than a string no client recognises.
    static func wireName(_ reason: LivePushDefault) -> String {
        switch reason {
        case .on: PeerDocument.LivePushDefaultName.on
        case .offBetweenAppleDevices: PeerDocument.LivePushDefaultName.offBetweenAppleDevices
        case .offForUnrecognisedPlatform: PeerDocument.LivePushDefaultName.offForUnrecognisedPlatform
        }
    }

    /// Exchanges indexes with every live peer now rather than on the timer.
    public func syncNow() async -> ActionDocument {
        let asked = await session.resync()
        guard asked > 0 else { return .refused("no peers are paired with this device") }
        return .succeeded("asked \(asked) peer\(asked == 1 ? "" : "s") to sync")
    }
}
