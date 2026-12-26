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
    /// - Returns: Acceptance for a queued file copy, the storage result for another
    ///   copy, or why it was refused. File storage can fail after acceptance.
    ///
    /// The encoded size is checked before decoding allocates the full payload.
    /// Foreign submissions are ordered by capture time before intake can suspend;
    /// watched captures use the backend's foreign-copy observation time.
    public func submit(_ request: SubmitRequest) async -> ActionDocument {
        let capturedAt = request.captureDate(arrivingAt: Date())
        guard request.isWithinEncodedLimit else {
            let decision = CaptureDecision.rejectedTooLarge(byteCount: SubmitRequest.encodedSizeLimit)
            noteSubmittedCopy(at: capturedAt)
            await intake.take(decision, into: self)
            return .refused("that clip is over the \(SubmitRequest.sizeLimit)-byte limit")
        }
        guard let payloads = request.decodedRepresentations() else {
            noteSubmittedCopy(at: capturedAt)
            await intake.take(.rejectedUnreadable, into: self)
            return .refused("one of the representations was not valid base64")
        }
        refreshShellExtensionRegistration()

        let write = request.isConcealed ? nil : selectionWrite(matching: payloads)
        lastSelectionWrite = nil
        if write == .handoff { return .succeeded("already recorded") }
        let decision = Self.decision(on: request, payloads: payloads, capturedAt: capturedAt)
        if write != .copy, decision.item != nil || decision.isRefusedCopy {
            noteSubmittedCopy(at: capturedAt)
        }
        let capture = await intake.take(decision, isOwnWrite: write == .copy, into: self)
        if let item = decision.item, item.kind.isFileSystemEntry {
            return .succeeded("accepted")
        }
        return Self.submissionAnswer(await capture.value, decision: decision)
    }

    /// Remembers a foreign submission without moving a newer observation backwards.
    /// - Parameter capturedAt: When the client saw the copy, before delivery.
    private func noteSubmittedCopy(at capturedAt: Date) {
        if let lastSubmittedCopyAt, lastSubmittedCopyAt <= Date(), lastSubmittedCopyAt >= capturedAt {
            return
        }
        lastSubmittedCopyAt = capturedAt
    }

    /// Describes a completed capture to its submitting client.
    /// - Parameters:
    ///   - outcome: The completed intake result.
    ///   - decision: The original decision, carrying any refusal reason.
    /// - Returns: The action reply for this capture.
    private static func submissionAnswer(
        _ outcome: CaptureIntake.Outcome, decision: CaptureDecision
    ) -> ActionDocument {
        switch outcome {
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

    /// Judges a submission. One with no content and no concealment mark is a
    /// copy the client could not read.
    ///
    /// - Parameters:
    ///   - request: The submission.
    ///   - payloads: Its decoded representations.
    ///   - capturedAt: The date to record it under.
    /// - Returns: What the capture rules make of it.
    private static func decision(
        on request: SubmitRequest, payloads: [String: Data], capturedAt: Date
    ) -> CaptureDecision {
        guard !payloads.isEmpty || request.isConcealed else { return .rejectedUnreadable }
        return CaptureRules().decide(
            LinuxSubmission.snapshot(
                representations: payloads,
                sourceApplication: request.sourceApplication,
                isConcealed: request.isConcealed,
                capturedAt: capturedAt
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
