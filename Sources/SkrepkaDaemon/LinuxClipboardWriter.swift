import Foundation
import SkrepkaCore
import SkrepkaLinuxPlatform
import SkrepkaSync

/// Spells a ``SkrepkaCore/PastePlan`` as the targets a Linux selection offers.
///
/// A type `RepresentationKeyMap` has no Linux target for is left out rather
/// than offered under an invented name. No Linux application would know to ask
/// for it, and a target advertised with bytes nothing can read is worse than
/// one that was never offered — a toolkit that picks the richest target it
/// recognises would pick that one.
enum LinuxClipboardWriter {
    /// The targets to offer, empty when the plan holds nothing Linux can name.
    ///
    /// The caller must check for that: setting a selection with no targets
    /// claims the clipboard and serves nothing, which loses whatever was on it.
    ///
    /// Files are offered as one list, in both Linux spellings. Files received
    /// from a peer are offered as text by their local URIs rather than their
    /// names, so that an app that asks for text first can still open them.
    static func targets(for plan: PastePlan) -> [String: Data] {
        var targets: [String: Data] = [:]
        for (type, data) in plan.items.first?.representations ?? [:] {
            guard let canonical = RepresentationKeyMap.canonical(forUTI: type),
                let target = RepresentationKeyMap.linuxTarget(forCanonical: canonical)
            else { continue }
            targets[target] = data
        }
        let files = plan.items.compactMap(\.fileURL)
        targets.merge(LinuxRepresentationMap.fileListTargets(files)) { _, list in list }
        if plan.replacesRow, !files.isEmpty {
            let uris = files.map(\.absoluteString).joined(separator: "\n")
            targets["text/plain;charset=utf-8"] = Data(uris.utf8)
        }
        return targets
    }
}
