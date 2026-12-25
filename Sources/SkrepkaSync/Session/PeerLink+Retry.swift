import Foundation

extension PeerLink {
    /// Interrupts a retry delay when the peer has proved it is present.
    func retryNow() {
        guard isWaitingToRetry else { return }
        retryRequested = true
    }

    /// Waits for the delay or fresh evidence of the peer, returning on cancellation.
    /// - Parameter delay: The failure backoff to wait out.
    func waitToRetry(for delay: Duration) async {
        isWaitingToRetry = true
        retryRequested = false
        defer { isWaitingToRetry = false }
        let deadline = ContinuousClock.now.advanced(by: delay)
        while !Task.isCancelled, !retryRequested, ContinuousClock.now < deadline {
            do {
                try await Task.sleep(
                    for: min(Self.resyncPollInterval, ContinuousClock.now.duration(to: deadline)))
            } catch { return }
        }
    }
}
