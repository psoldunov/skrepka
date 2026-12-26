import Foundation

/// Ends the first subscription and keeps the returned daemon's subscription alive.
actor HistorySubscriptions {
    private var count = 0
    private let allowed: AsyncStream<Void>
    private let ended: AsyncStream<Void>
    private let ready: AsyncStream<Void>.Continuation
    private let lifetime: AsyncStream<Void>

    /// Configures when each subscription opens and ends.
    /// - Parameters:
    ///   - allowed: Holds back the first subscription until finished.
    ///   - ended: Keeps the first subscription alive until finished.
    ///   - ready: Reports that the second subscription is being consumed.
    ///   - lifetime: Keeps that subscription alive until shutdown.
    init(
        allowed: AsyncStream<Void>,
        ended: AsyncStream<Void>,
        ready: AsyncStream<Void>.Continuation,
        lifetime: AsyncStream<Void>
    ) {
        self.allowed = allowed
        self.ended = ended
        self.ready = ready
        self.lifetime = lifetime
    }

    /// Supplies a stream that disconnects, followed by a live replacement.
    /// - Returns: The next daemon's history subscription.
    func next() async -> AsyncStream<Void> {
        count += 1
        if count == 1 {
            for await _ in allowed {}
            let ended = ended
            return AsyncStream(unfolding: {
                for await _ in ended {}
                return nil
            })
        }
        let ready = ready
        let lifetime = lifetime
        return AsyncStream(unfolding: {
            ready.yield(())
            ready.finish()
            for await _ in lifetime { break }
            return nil
        })
    }
}
