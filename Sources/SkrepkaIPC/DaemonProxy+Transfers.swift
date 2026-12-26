extension DaemonProxy {
    /// Every entry whose bytes are arriving now.
    public func transfers() async throws -> TransfersDocument {
        try await invoke(SkrepkaInterface.Member.transfers, ())
    }

    /// One snapshot per `TransfersChanged`, until the caller stops reading or
    /// the connection ends.
    ///
    /// Subscribed before the match rule is added, for the reason
    /// ``pairingRequests()`` gives. A snapshot this build cannot read is
    /// skipped rather than ending the stream: the next one replaces it whole.
    public func transferChanges() async throws -> AsyncStream<TransfersDocument> {
        try await subscribe(SkrepkaInterface.Signal.transfersChanged)
    }
}
