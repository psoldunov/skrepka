import Foundation

/// How another device is doing, as one sentence and how good that is — the
/// line under its name in both Settings windows and in `skrepka peers`.
///
/// One sentence, chosen by what the user most needs to know now: a failure
/// outranks being out of reach, which outranks the last exchange.
public struct PeerStatus: Sendable, Hashable {
    public enum Level: Sendable {
        case good, neutral, warning
    }

    public let level: Level
    public let sentence: String

    /// A paired device.
    ///
    /// A device that is off the network fails to resolve, over and over; that
    /// is absence, not a fault.
    public init(
        fingerprint: String,
        link: LinkStatus,
        isSighted: Bool,
        lastSyncedAt: Date?,
        now: Date
    ) {
        switch link {
        case .failed(let failure) where isSighted || failure != .notFound:
            (level, sentence) = (.warning, failure.sentence)
        case .connecting:
            (level, sentence) = (.neutral, "Connecting…")
        case _ where !isSighted:
            (level, sentence) = (.neutral, "Not on this network right now")
        default:
            level = link == .up ? .good : .neutral
            sentence = lastSyncedAt.map { "Synced \(Self.ago($0, now: now))" } ?? "Paired — \(fingerprint)"
        }
    }

    /// A paired device whose link failed, from a daemon too old to say why in a
    /// ``LinkFailure``.
    ///
    /// - Parameter reason: The daemon's own words.
    public init(failedBecause reason: String) {
        (level, sentence) = (.warning, reason)
    }

    /// A device in sight that is not paired.
    public init(strangerWithFingerprint fingerprint: String, isAcceptingPairing: Bool) {
        level = .neutral
        sentence = "\(isAcceptingPairing ? "On this network" : "Not accepting new pairings") — \(fingerprint)"
    }

    /// Coarse on purpose: a row redraws when this changes, and one counting
    /// seconds would redraw on every poll.
    private static func ago(_ date: Date, now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(date)) / 60)
        switch minutes {
        case 0: return "just now"
        case 1: return "1 minute ago"
        case ..<60: return "\(minutes) minutes ago"
        case ..<120: return "1 hour ago"
        case ..<1440: return "\(minutes / 60) hours ago"
        default: return "more than a day ago"
        }
    }
}
