import Foundation
import Logging
import SkrepkaCore
import SkrepkaSync

// Files copied on another device, and what this daemon puts on the clipboard
// for them.
//
// A file row from another machine names paths that exist only there. Written
// here as it arrived, Dolphin pasted "/Users/…/CleanShot … .png does not
// exist". So every write of a row — a live push, `skrepka copy`, the picker's
// `CopyAs` — goes through ``pastePlan(for:style:)``, which never hands a foreign
// path to the clipboard.
extension Daemon {
    /// Where files received from peers are written. See `DaemonOptions.fileCacheRoot`.
    ///
    /// `nonisolated` because it is derived from two `let`s and reads no state.
    nonisolated var fileCache: FileCache {
        FileCache(root: options.fileCacheRoot(environment: environment))
    }

    /// Hands the store its cache, so deleting a row removes its files, and
    /// removes whatever a crash or an older build left behind.
    func startFileCache() async {
        await store.setFileCache(fileCache)
        let removed = await store.sweepFileCache()
        if removed > 0 {
            logger.info(
                "removed files received for rows that no longer exist",
                metadata: ["count": .stringConvertible(removed)])
        }
    }

    /// This device's identity as the store records it in `origin_device_id`,
    /// or nil when there is none and none can be made.
    ///
    /// The store's copy is set only while sync runs; with sync off the rows
    /// from an earlier run still carry the device's own hex, and reading it
    /// from the key file is what keeps them local.
    func localDeviceHex() async -> String? {
        if let deviceID = await store.localDeviceID { return deviceID.hex }
        do {
            return try await trust.localIdentity().deviceID.hex
        } catch {
            logger.error(
                "could not read this device's identity; treating every synced file row as foreign",
                metadata: ["error": .string(String(describing: error))])
            return nil
        }
    }

    /// ``localDeviceHex()``, asked only when a row records an origin at all —
    /// a history with none needs no answer, and a daemon that has never run
    /// sync should not make itself a key to find that out.
    func localDeviceHex(ifAnyOf listing: [SQLiteHistoryStore.ClipListing]) async -> String? {
        guard listing.contains(where: { $0.originDeviceID != nil }) else { return nil }
        return await localDeviceHex()
    }

    /// Whether a row with this origin was recorded by another device.
    ///
    /// A row with no origin was recorded here before this device had an
    /// identity. When this device's own identity is unknown, any origin is
    /// foreign — the safe side: a local file row pastes as its names, where
    /// the other answer pastes a path that does not exist.
    static func isForeign(origin: String?, local: String?) -> Bool {
        guard let origin else { return false }
        return origin != local
    }

    /// Whether a listed row must be treated as another device's: its origin
    /// says so, or it names an origin and may have been learned from a peer
    /// that claimed this device.
    ///
    /// - Parameters:
    ///   - listing: the stored row.
    ///   - local: this device's identity as hex, nil when unknown.
    /// - Returns: true when the row's file references must not be trusted.
    static func isForeign(_ listing: SQLiteHistoryStore.ClipListing, local: String?) -> Bool {
        isForeign(origin: listing.originDeviceID, local: local)
            || (listing.originDeviceID != nil && listing.mayBeLearned)
    }

    /// What a row puts on the clipboard, any files a peer sent with it written
    /// to the cache first. Off this actor: that is up to 32 MB of writes.
    @concurrent
    nonisolated func pastePlan(for row: PastePlan.Row, style: PasteStyle) async -> PastePlan? {
        PastePlan(row, style: style) { bundle in
            try FileMaterializer.materialize(bundle, contentHash: row.contentHash, in: fileCache)
        }
    }
}
