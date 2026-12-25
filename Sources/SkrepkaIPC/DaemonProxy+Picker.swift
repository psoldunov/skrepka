extension DaemonProxy {
    // MARK: - Reading

    /// The entries matching `query`, best first. `limit` of 0 is every match.
    public func search(_ query: String, limit: UInt32 = 0) async throws -> HistoryDocument {
        try await invoke(SkrepkaInterface.Member.search, (query, limit))
    }

    /// The picture one entry holds. `maxBytes` is capped at
    /// ``PreviewDocument/defaultByteLimit``; 0 uses that cap.
    public func preview(_ selector: ClipSelector, maxBytes: UInt32 = 0) async throws -> PreviewDocument {
        try await invoke(SkrepkaInterface.Member.preview, (selector, maxBytes))
    }

    /// Asks the daemon for the picture of one file in a copied selection.
    ///
    /// - Parameters:
    ///   - selector: The entry whose selection to look in.
    ///   - index: Which file, counting from 0: in copy order for an entry
    ///     copied on this device, in the held file bundle's order for one
    ///     from a peer, which omits folders and unreadable files. See
    ///     ``SkrepkaInterface/Member/previewLayer``.
    ///   - maxBytes: The largest picture to accept; 0 uses
    ///     ``PreviewDocument/defaultByteLimit``.
    /// - Returns: The picture, or a document with no data saying why not.
    /// - Throws: An ``IPCError`` when the call fails or the reply does not decode.
    public func previewLayer(
        _ selector: ClipSelector,
        index: UInt32,
        maxBytes: UInt32 = 0
    ) async throws -> PreviewDocument {
        try await invoke(SkrepkaInterface.Member.previewLayer, (selector, (index, maxBytes)))
    }

    // MARK: - Acting

    /// Copies the selected entry in the requested style and reports whether it was written.
    public func copy(_ selector: ClipSelector, style: CopyStyle) async throws -> ActionDocument {
        try await invoke(SkrepkaInterface.Member.copyAs, (selector, style))
    }

    /// Sets the selected entry’s pinned state and reports the outcome.
    public func setPinned(_ selector: ClipSelector, _ pinned: Bool) async throws -> ActionDocument {
        try await invoke(SkrepkaInterface.Member.setPinned, (selector, pinned))
    }

    /// Removes the selected entry and reports the outcome.
    public func delete(_ selector: ClipSelector) async throws -> ActionDocument {
        try await invoke(SkrepkaInterface.Member.delete, selector)
    }

    /// Clears history, optionally preserving pinned entries.
    public func clear(keepingPinned: Bool) async throws -> ActionDocument {
        try await invoke(SkrepkaInterface.Member.clear, keepingPinned)
    }

    // MARK: - Watching

    /// One element per `HistoryChanged`, until the caller stops reading or the
    /// connection ends.
    ///
    /// Subscribed before the match rule is added, for the reason
    /// ``pairingRequests()`` gives: the rule is what starts the bus routing the
    /// signal here, so a change emitted between the two would otherwise reach a
    /// connection with nobody reading.
    public func historyChanges() async throws -> AsyncStream<Void> {
        try await subscribe(SkrepkaInterface.Signal.historyChanged)
    }
}
