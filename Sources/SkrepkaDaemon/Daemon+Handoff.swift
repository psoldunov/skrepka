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
    /// - Returns: the write, or nil when nothing should be written: no session
    ///   to write to — GNOME Wayland, where the Shell extension submits clips
    ///   instead — or nothing a Linux clipboard takes.
    func handoff(
        _ meta: SyncClipMeta,
        payloads: [RepresentationKey: Data]
    ) async -> (@Sendable () async -> Void)? {
        // The bytes of a large push land after the row they belong to.
        notifyHistoryChanged()
        let targets = await handoffTargets(meta, payloads: payloads)
        guard !targets.isEmpty, let clipboard else { return nil }
        return { await clipboard.session.setSelection(targets, as: .handoff) }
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
