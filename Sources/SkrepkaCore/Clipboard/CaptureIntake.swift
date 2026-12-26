import Foundation

/// Stores accepted captures and offers them to peers.
package protocol CaptureSink: Sendable {
    associatedtype Ticket: Sendable
    var fileLimit: Int { get async }

    /// Notes a copy of `contentHash` and returns its offer ticket.
    func noteCopy(_ contentHash: String) async -> Ticket
    /// Ends a waiting push when a copy is refused.
    func noteRefusedCopy() async
    /// Notes an own copy of `contentHash` and returns its offer ticket.
    func noteOwnCopy(_ contentHash: String) async -> Ticket
    /// Prepares and stores `item`, returning its stored form or nil on failure.
    func record(_ item: ClipItem) async -> ClipItem?
    /// Stores `item` without file reads, returning its stored form or nil on failure.
    func recordUnread(_ item: ClipItem) async -> ClipItem?
    /// Offers stored `item` to peers using `ticket`.
    func offer(_ item: ClipItem, ticket: Ticket) async
}

/// Routes captures through cancellable preparation to storage and peers.
/// Files read serially with one waiting; displaced copies store without file reads.
/// Text and image storage completes before `take` returns. Only the newest is offered.
package actor CaptureIntake {
    /// What became of one decision.
    package enum Outcome: Sendable, Equatable {
        case recorded(contentHash: String)
        case storeFailed
        case refused
        /// The capture was invalidated or the intake stopped.
        case dropped
    }

    private struct Copy {
        let item: ClipItem
        let generation: UUID
        let fileLimit: Int
        /// Nil when a newer copy already owns the clipboard.
        let offer: (@Sendable (ClipItem) async -> Void)?
        let watcher: ClipboardWatcher?
        let sink: any CaptureSink
    }

    private var generation = UUID()
    private var captureTasks: [UUID: Task<Outcome, Never>] = [:]
    private var newest: ClipItem.ID?
    private var isReadingFile = false
    /// Grants or refuses the waiting copy's file read.
    private var waitingFile: AsyncStream<Bool>.Continuation?
    private var isStopped = false

    package init() {}

    /// Takes a capture decision through storage and offering.
    /// - Parameters:
    ///   - decision: The capture rules' result.
    ///   - watcher: The watcher verifying clipboard ownership, or nil for submissions.
    ///   - isOwnWrite: Whether this is Skrepka's own clipboard write.
    ///   - sink: The storage and offer destination.
    /// - Returns: The outcome task; only file preparation outlives this call.
    @discardableResult
    package func take<Sink: CaptureSink>(
        _ decision: CaptureDecision,
        from watcher: ClipboardWatcher? = nil,
        isOwnWrite: Bool = false,
        into sink: Sink
    ) async -> Task<Outcome, Never> {
        guard let item = decision.item else {
            newest = nil
            if decision.isRefusedCopy { await sink.noteRefusedCopy() }
            return Task { .refused }
        }
        let acceptedGeneration = generation
        newest = item.id
        let fileLimit = await sink.fileLimit
        let isNewest = await watcher?.isNewest(item.id) ?? true
        let watchedOwnWrite = await watcher?.takeOwnWrite(item.id) ?? false
        let ticket =
            isNewest
            ? ((isOwnWrite || watchedOwnWrite)
                ? await sink.noteOwnCopy(item.contentHash) : await sink.noteCopy(item.contentHash))
            : nil
        let copy = Copy(
            item: item,
            generation: acceptedGeneration,
            fileLimit: fileLimit,
            offer: ticket.map { ticket in { @Sendable item in await sink.offer(item, ticket: ticket) } },
            watcher: watcher,
            sink: sink
        )
        guard acceptedGeneration == generation, !isStopped else { return Task { .dropped } }
        let task = queue(copy)
        if !item.kind.isFileSystemEntry { _ = await task.value }
        return task
    }

    /// Invalidates captures accepted before a history clear.
    package func invalidate() {
        generation = UUID()
        newest = nil
        for task in captureTasks.values { task.cancel() }
        waitingFile?.yield(false)
        waitingFile = nil
    }

    /// Drops the waiting file copy, and whatever the one being read finds.
    package func stop() {
        isStopped = true
        waitingFile?.yield(false)
        waitingFile = nil
    }

    /// Tracks capture preparation, serializing file reads with at most one waiting.
    /// - Parameter copy: The accepted copy to read.
    /// - Returns: The task that records or drops the copy.
    private func queue(_ copy: Copy) -> Task<Outcome, Never> {
        let turn: AsyncStream<Bool>?
        if !copy.item.kind.isFileSystemEntry {
            turn = nil
        } else if isReadingFile {
            waitingFile?.yield(false)
            let stream = AsyncStream<Bool>.makeStream()
            waitingFile = stream.continuation
            turn = stream.stream
        } else {
            isReadingFile = true
            turn = nil
        }
        let id = UUID()
        let task = Task {
            defer { captureTasks[id] = nil }
            guard copy.item.kind.isFileSystemEntry else {
                return await finish(copy) { await $0.record(copy.item) }
            }
            guard let turn else { return await read(copy) }
            let mayRead = await turn.first { _ in true } ?? false
            return mayRead ? await read(copy) : await finish(copy) { await $0.recordUnread(copy.item) }
        }
        captureTasks[id] = task
        return task
    }

    /// Reads a copy under both file limits and releases the next waiting read.
    /// - Parameter copy: The accepted copy to read.
    /// - Returns: The storage outcome.
    private func read(_ copy: Copy) async -> Outcome {
        let limit = min(copy.fileLimit, await copy.sink.fileLimit)
        let bundled = await FileBundleReader.attachingBundle(to: copy.item, limit: limit)
        let outcome = await finish(copy) { await $0.record(bundled) }
        isReadingFile = waitingFile != nil
        waitingFile?.yield(true)
        waitingFile = nil
        return outcome
    }

    /// Stores a copy, then offers it while it is the newest.
    /// - Parameters:
    ///   - copy: The accepted copy and its clear generation.
    ///   - record: The sink operation that prepares and stores the copy.
    /// - Returns: The storage outcome, or dropped when invalidated.
    private func finish(
        _ copy: Copy, record: @Sendable (any CaptureSink) async -> ClipItem?
    ) async -> Outcome {
        guard !isStopped, copy.generation == generation else { return .dropped }
        let recorded = await record(copy.sink)
        guard copy.generation == generation else { return .dropped }
        guard let stored = recorded else { return .storeFailed }
        let id = copy.item.id
        if let offer = copy.offer, newest == id, await copy.watcher?.isNewest(id) ?? true {
            await offer(stored)
        }
        return .recorded(contentHash: stored.contentHash)
    }
}

extension CaptureSink {
    /// Treats an own write as a copy unless the sink distinguishes picks.
    package func noteOwnCopy(_ contentHash: String) async -> Ticket {
        await noteCopy(contentHash)
    }
}
