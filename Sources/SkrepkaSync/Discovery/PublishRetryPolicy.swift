import Foundation

/// What to do about an advertisement that would not publish.
enum PublishRecovery: Sendable, Hashable {
    /// Schedule nothing. The browse reaching ``DiscoveryEvent/ready`` is the
    /// retry, and it arrives by itself the moment macOS grants access.
    case waitForAccess

    /// Try again after this long.
    case retry(after: Duration)

}

/// Waits for permission, or retries a failed publication until sharing stops.
/// A denied Local Network permission needs no timer: the browse already waits for that grant.
enum PublishRetryPolicy: Sendable {
    /// Retry delays, remaining at the last until sharing is stopped.
    static let delays: [Duration] = [.seconds(1), .seconds(5), .seconds(15)]

    /// How long a confirmed record must survive to refill the retry schedule.
    static let stablePublication: Duration = .seconds(30)

    /// What should happen after a publish failed, given how many times it has
    /// already been retried.
    ///
    /// - Parameters:
    ///   - error: What the publish threw.
    ///   - attempts: Retries already made for this failure, so 0 the first time
    ///     and never negative. Reset after a stable publication.
    /// - Returns: Whether to wait for access or retry, and after how long.
    static func recovery(from error: any Error, afterAttempts attempts: Int) -> PublishRecovery {
        if let error = error as? DiscoveryError, error == .localNetworkDenied {
            return .waitForAccess
        }
        return .retry(after: delays[min(attempts, delays.count - 1)])
    }
}
