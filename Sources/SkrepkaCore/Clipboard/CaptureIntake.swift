import Foundation

/// Where ``CaptureIntake`` sends what it lets through: the app's composition
/// root on each platform.
package protocol CaptureSink: Sendable {
    /// One copy's right to be offered.
    associatedtype Ticket: Sendable
    /// The most bytes of copied files' contents the user lets Skrepka keep.
    var fileLimit: Int { get async }

    /// An accepted copy is about to be prepared, so any push still waiting for
    /// the clipboard has lost it.
    ///
    /// - Returns: the ticket ``offer(_:ticket:)`` is made with.
    func noteCopy(_ contentHash: String) async -> Ticket
    /// Something was copied that the rules refused, which ends a waiting push
    /// as a recorded copy does.
    func noteRefusedCopy() async
    /// Notes a captured own write without outdating a newer pick.
    func noteOwnCopy(_ contentHash: String) async -> Ticket
    /// Stores a copy, opening the files it names for what its row shows. Asked
    /// for one file copy at a time.
    ///
    /// - Returns: the item as it was stored, or nil when it was not.
    func record(_ item: ClipItem) async -> ClipItem?
    /// Stores a file copy as the clipboard described it, without touching the
    /// disk its files are on.
    ///
    /// - Returns: the item as it was stored, or nil when it was not.
    func recordUnread(_ item: ClipItem) async -> ClipItem?
    /// Offers a stored copy to peers.
    func offer(_ item: ClipItem, ticket: Ticket) async
}

/// Takes every capture decision, watched or submitted, and sees it through.
///
/// - A refused copy ends a push still waiting for the clipboard.
/// - Text and pictures are stored before ``take(_:from:into:)`` returns.
/// - Copied files are opened outside the caller's loop, one copy at a time with
///   one more waiting. A newer file copy takes the waiting one's place, which
///   is stored at once with its files unopened, so a stalled disk holds up
///   neither other copies nor memory.
/// - A copy is offered to peers only after it is stored, and only while it is
///   still the newest.
package actor CaptureIntake {
    /// What became of one decision.
    package enum Outcome: Sendable, Equatable {
        case recorded(contentHash: String)
        case storeFailed
        case refused
        /// The intake stopped first, or the capture was invalidated.
        case dropped
    }

    private struct Copy {
        let item: ClipItem
        let generation: UUID
        let fileLimit: Int
        /// Offers the copy as it was stored. Nil when something newer was on the
        /// clipboard already.
        let offer: (@Sendable (ClipItem) async -> Void)?
        let watcher: ClipboardWatcher?
        let sink: any CaptureSink
    }

    private var generation = UUID()
    private var captureTasks: [UUID: Task<Outcome, Never>] = [:]
    private var newest: ClipItem.ID?
    private var isReadingFile = false
    /// Tells the waiting file copy whether it may read its files. Nil while
    /// none waits, as when none is being read.
    private var waitingFile: AsyncStream<Bool>.Continuation?
    private var isStopped = false

    package init() {}

    /// Takes one decision.
    ///
    /// - Parameters:
    ///   - decision: The capture rules' result for the observed clipboard content.
    ///   - isOwnWrite: Whether a submitted decision came from the current own write.
    ///   - sink: The destination that stores and offers accepted copies.
    ///   - watcher: the watcher that made the decision, asked whether the copy
    ///     is still on the clipboard. Nil for a copy a client submitted.
    /// - Returns: a task that finishes with the outcome. Only a file copy's is
    ///   still running when this returns.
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

    /// Serializes file reads for `copy`, keeping at most one waiting.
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

    /// Reads `copy` under both file limits and releases the next waiting read.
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

    /// Stores a copy with `record`, then offers it while it is the newest.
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
