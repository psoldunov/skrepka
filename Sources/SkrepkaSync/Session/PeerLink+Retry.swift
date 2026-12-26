import Foundation
import SkrepkaRules

extension PeerLink {
    /// Remembers fresh reachability evidence until the next attempt starts.
    func retryNow() {
        retryRequested = true
    }

    /// Waits for the delay, shortening only failures to reach the peer when fresh evidence arrives.
    /// - Parameter delay: The failure backoff to wait out.
    func waitToRetry(for delay: Duration) async {
        let deadline = ContinuousClock.now.advanced(by: delay)
        while !Task.isCancelled, ContinuousClock.now < deadline {
            if retryRequested, failureWasUnreachable { return }
            do {
                try await Task.sleep(
                    for: min(Self.resyncPollInterval, ContinuousClock.now.duration(to: deadline)))
            } catch { return }
        }
    }

    /// Classifies whether new reachability evidence can address a connection failure.
    /// - Parameter error: The last attempt's failure.
    /// - Returns: Whether it failed before reaching the peer.
    static func failedToReachPeer(_ error: any Error) -> Bool {
        switch LinkFailure(error) {
        case .noAnswer, .refused, .unreachable, .notFound: true
        default: false
        }
    }
}
