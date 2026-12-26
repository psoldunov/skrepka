import Foundation
import SkrepkaCore
import SkrepkaLinuxPlatform
import SkrepkaSync

/// Content a peer pushed, put onto this machine's clipboard.
extension Daemon {
    /// Prepares what a peer pushed for the clipboard.
    ///
    /// Written as a ``SkrepkaLinuxPlatform/SelectionWrite/handoff``, which is
    /// what keeps it out of capture.
    ///
    /// A large push may deliver its bytes after its row, so observers are
    /// notified of committed row and payload changes independently of selection preparation.
    /// - Parameters:
    ///   - meta: The peer's description of the pushed row.
    ///   - payloads: The available bytes keyed by wire representation.
    /// - Returns: the write, or nil when nothing should be written: no session
    ///   to write to — GNOME Wayland, where the Shell extension submits clips
    ///   instead — or nothing a Linux clipboard takes.
    func handoff(
        _ meta: SyncClipMeta,
        payloads: [RepresentationKey: Data]
    ) async -> (@Sendable () async -> Void)? {
        let pick = latestPick
        let foreignChangeCount = clipboard?.session.foreignChangeCount
        let targets = await handoffTargets(meta, payloads: payloads)
        guard !targets.isEmpty, clipboard != nil else { return nil }
        return {
            _ = await self.setSelection(
                targets, as: .handoff, pick: pick, foreignChangeCount: foreignChangeCount)
        }
    }

    /// Writes and remembers one selection without copying its payload storage.
    /// - Parameters:
    ///   - targets: The target names and bytes offered by the session.
    ///   - purpose: Whether capture should record this write.
    ///   - pick: The pick or submitted-copy generation before preparation.
    ///   - foreignChangeCount: Foreign ownership observed before preparation.
    /// - Returns: Whether the still-current selection was queued for writing.
    func setSelection(
        _ targets: [String: Data],
        as purpose: SelectionWrite,
        pick: Int,
        foreignChangeCount: Int?
    ) async -> Bool {
        guard let clipboard, pick == latestPick,
            clipboard.session.foreignChangeCount == foreignChangeCount
        else { return false }
        lastSelectionWrite = (targets, purpose)
        await clipboard.session.setSelection(targets, as: purpose)
        return true
    }

    /// Identifies a nonempty submitted subset of the last selection's bytes.
    /// - Parameter payloads: Canonical representations submitted by GNOME.
    /// - Returns: The matching write purpose, or nil for another copy.
    func selectionWrite(matching payloads: [String: Data]) -> SelectionWrite? {
        guard let lastSelectionWrite, !payloads.isEmpty else { return nil }
        let matches = payloads.allSatisfy { type, bytes in
            if lastSelectionWrite.targets[type] == bytes { return true }
            guard let identifier = LinuxRepresentationMap.pasteboardType(forTarget: type) else {
                return false
            }
            return lastSelectionWrite.targets.contains { target, written in
                LinuxRepresentationMap.pasteboardType(forTarget: target) == identifier && written == bytes
            }
        }
        return matches ? lastSelectionWrite.purpose : nil
    }

    /// What a push offers applications here.
    ///
    /// Always as another device's row, whatever origin it claims: the claim is
    /// the sender's, and believing it would write the sender's file paths here.
    func handoffTargets(
        _ meta: SyncClipMeta,
        payloads: [RepresentationKey: Data]
    ) async -> [String: Data] {
        let row = PastePlan.Row(
            kind: ClipKind(rawValue: meta.kind) ?? .text,
            contents: ClipContents(
                payload: ClipPayload(representations: RepresentationKeyMap.utiKeyed(payloads)),
                fileURLs: []
            ),
            text: meta.preview,
            contentHash: meta.contentHash,
            isForeign: true
        )
        return await pastePlan(for: row, style: .rich).map(LinuxClipboardWriter.targets) ?? [:]
    }
}
