import Foundation
import Logging
import SkrepkaCore
import SkrepkaIPC
import SkrepkaLinuxPlatform
import SkrepkaSync

extension Daemon {
    /// Records a clip a client observed and this daemon could not.
    ///
    /// **The GNOME path.** Mutter implements no data-control protocol, so on a
    /// GNOME Wayland session `SessionProbe` finds nothing to watch and capture
    /// is dead; the Phase 8 Shell extension runs inside the compositor, where
    /// it can see a copy happen, and this is how it hands one over.
    ///
    /// The daemon applies its own `CaptureRules` to what arrives rather than
    /// trusting the client. A submission is a clipboard change from an
    /// untrusted-ish source on the same bus, and the exclusion list, the size
    /// ceiling and the privacy markers are exactly as relevant to it as to one
    /// the daemon read itself.
    ///
    /// - Parameter request: The client-observed clipboard representations and privacy hints.
    /// - Returns: Whether the clip was recorded, or why it was refused.
    ///
    /// The encoded size is checked before decoding allocates the full payload.
    public func submit(_ request: SubmitRequest) async -> ActionDocument {
        guard request.isWithinEncodedLimit else {
            let decision = CaptureDecision.rejectedTooLarge(byteCount: SubmitRequest.encodedSizeLimit)
            _ = await submissionIsOwnWrite(decision)
            await intake.take(decision, into: self)
            return .refused("that clip is over the \(SubmitRequest.sizeLimit)-byte limit")
        }
        guard let payloads = request.decodedRepresentations() else {
            return .refused("one of the representations was not valid base64")
        }
        refreshShellExtensionRegistration()

        let decision = Self.decision(on: request, payloads: payloads)
        let isOwnWrite = await submissionIsOwnWrite(decision)
        switch await intake.take(decision, isOwnWrite: isOwnWrite, into: self).value {
        case .recorded(let contentHash):
            return .succeeded("recorded", subject: contentHash)
        case .storeFailed:
            return .refused("that clip could not be stored")
        case .refused:
            return .refused(decision.rejectionLogMessage ?? "nothing in that clip could be recorded")
        case .dropped:
            return .refused("the daemon stopped before that clip was stored")
        }
    }

    /// Checks `decision` against the clipboard's current own write and returns its origin.
    /// A different submission permanently supersedes that generation, even while
    /// the backend is still reading the external selection and retains the old read.
    private func submissionIsOwnWrite(_ decision: CaptureDecision) async -> Bool {
        guard let clipboard else { return false }
        let generation = await clipboard.session.changeCount()
        guard case .ownWrite(let snapshot) = await clipboard.session.read(sourceBundleID: nil),
            await clipboard.session.changeCount() == generation
        else { return false }
        guard let submitted = decision.item,
            CaptureRules().decide(snapshot).item?.contentHash == submitted.contentHash
        else {
            supersededSubmissionWrite = (generation, snapshot)
            return false
        }
        return supersededSubmissionWrite?.generation != generation
            || supersededSubmissionWrite?.snapshot != snapshot
    }

    /// Judges a submission. One with no content and no concealment mark is a
    /// copy the client could not read.
    private static func decision(on request: SubmitRequest, payloads: [String: Data]) -> CaptureDecision {
        guard !payloads.isEmpty || request.isConcealed else { return .rejectedUnreadable }
        return CaptureRules().decide(
            LinuxSubmission.snapshot(
                representations: payloads,
                sourceApplication: request.sourceApplication,
                isConcealed: request.isConcealed
            ))
    }

    /// Registers the Shell extension, refreshes its heartbeat, or clears it on
    /// an explicit disable notification.
    public func setShellExtensionActive(_ active: Bool) -> ActionDocument {
        setShellExtensionActive(active, at: .now)
    }

    func setShellExtensionActive(
        _ active: Bool,
        at now: ContinuousClock.Instant
    ) -> ActionDocument {
        if active {
            refreshShellExtensionRegistration(at: now)
            return .succeeded("registered")
        }
        shellExtensionDeadline = nil
        return .succeeded("unregistered")
    }

    func refreshShellExtensionRegistration(at now: ContinuousClock.Instant = .now) {
        shellExtensionDeadline = now.advanced(by: Self.shellExtensionTimeout)
    }

    func isShellExtensionLive(at now: ContinuousClock.Instant = .now) -> Bool {
        guard let deadline = shellExtensionDeadline else { return false }
        guard now <= deadline else {
            shellExtensionDeadline = nil
            return false
        }
        return true
    }
}
