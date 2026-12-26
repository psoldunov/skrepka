import Foundation

#if canImport(os)
    import os
#else
    import Logging
#endif

/// Watches a ``ClipboardSource`` and emits every capture that survives the
/// privacy rules.
///
/// Two modes, and the source picks which one. A source that can push says so
/// with ``ClipboardSource/changeNotifications()``, and then no timer runs at
/// all — X11's `XFixesSelectionNotify` and Wayland's data-control protocols
/// both arrive that way. A source that cannot push has to be polled, which is
/// macOS: `NSPasteboard.h` in the macOS 26 SDK declares no change notification
/// of any kind. Reading `changeCount` is a single IPC round-trip, so a 200 ms
/// cadence costs almost nothing and is imperceptible in a copy-then-hotkey
/// flow.
///
/// An `actor` rather than a main-actor type on purpose: per SE-0466
/// declarations inside an actor are exempt from the app target's default
/// isolation, so this stays off the main actor without annotation.
public actor ClipboardWatcher {
    /// Samples the current app and takes the activations since the previous sample.
    public typealias SourceProvider = @Sendable () async -> SourceObservation
    /// The app in front and the distinct apps activated during the interval.
    public typealias SourceObservation = (frontmost: String?, activated: Set<String>)

    private let source: any ClipboardSource
    private let pollInterval: Duration
    private let sourceProvider: SourceProvider

    /// Identity of the last selection this watcher has dealt with, or nil while
    /// it is not watching.
    private var lastChangeCount: Int?
    /// Every app that may have made a change since ``lastChangeCount``: the one
    /// in front then, and each one sampled after it.
    private var appsSeen: Set<String> = []
    /// The last copy captured, until something else lands on the clipboard.
    private var newestCapture: (id: ClipItem.ID, changeCount: Int)?
    /// Whichever of the two loops ``start()`` chose. One property, because only
    /// one of them ever runs.
    private var watchTask: Task<Void, Never>?
    private var continuation: AsyncStream<CaptureDecision>.Continuation?
    private var rules: CaptureRules
    /// How many of Skrepka's own writes are being made right now.
    private var ownWrites = 0
    private var ownCopies: Set<ClipItem.ID> = []

    /// Creates a watcher for the supplied clipboard, privacy rules, and app observations.
    ///
    /// - Parameters:
    ///   - source: Where clippings come from. No default: the previous one
    ///     built an `NSPasteboard` reader in the argument list, which reached
    ///     for the live system clipboard from inside a test.
    ///   - rules: The current capture rules.
    ///   - pollInterval: How often to look. Applies only when `source` has to
    ///     be polled — a source that delivers notifications is never on a
    ///     timer, and this is ignored entirely.
    ///   - sourceProvider: Supplies and drains foreground app observations.
    public init(
        source: any ClipboardSource,
        rules: CaptureRules = CaptureRules(),
        pollInterval: Duration = .milliseconds(200),
        sourceProvider: @escaping SourceProvider = { (nil, []) }
    ) {
        self.source = source
        self.rules = rules
        self.pollInterval = pollInterval
        self.sourceProvider = sourceProvider
    }

    /// Starts watching and returns the stream of decisions. Calling it again
    /// replaces the previous stream.
    ///
    /// Baselines the change counter before the first look, so the clipboard's
    /// existing contents are not recaptured — and so an event-driven source
    /// does not spend its first real notification establishing that baseline.
    /// If supplied, `maximumPendingDecisions` keeps only that many of the
    /// newest decisions while the consumer is busy. Nil keeps every decision.
    public func start(maximumPendingDecisions: Int? = nil) async -> AsyncStream<CaptureDecision> {
        stop()
        appsSeen = Set([await sourceProvider().frontmost].compactMap(\.self))
        lastChangeCount = await source.changeCount()
        let (stream, continuation) = AsyncStream<CaptureDecision>.makeStream(
            bufferingPolicy: maximumPendingDecisions.map { .bufferingNewest(max(0, $0)) } ?? .unbounded
        )
        self.continuation = continuation
        watchTask =
            if let notifications = await source.changeNotifications() {
                notificationLoop(notifications)
            } else {
                pollingLoop()
            }
        return stream
    }

    /// Push mode: one look per notification, and nothing on a timer.
    private func notificationLoop(_ notifications: AsyncStream<Void>) -> Task<Void, Never> {
        Task { [weak self, continuation] in
            for await _ in notifications {
                guard !Task.isCancelled else { return }
                await self?.checkForChange()
            }
            continuation?.finish()
        }
    }

    /// Poll mode, for a source that cannot say when it changed.
    private func pollingLoop() -> Task<Void, Never> {
        Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkForChange()
                // The only thing this throws is cancellation, which the loop
                // condition handles on the next pass.
                try? await Task.sleep(for: self?.pollInterval ?? .milliseconds(200))
            }
        }
    }

    public func stop() {
        watchTask?.cancel()
        watchTask = nil
        continuation?.finish()
        continuation = nil
        lastChangeCount = nil
        newestCapture = nil
        ownCopies = []
    }

    /// Makes one of Skrepka's own writes to the clipboard, and never captures it.
    ///
    /// Only the change `write` names is skipped. A copy the user makes as soon
    /// as it returns is captured like any other.
    ///
    /// - Parameter write: writes the clipboard and returns the change count the
    ///   write left, nil when it wrote nothing, with whatever the caller wants
    ///   to know about it. `hasSeen` tells it whether this watcher has dealt
    ///   with a change. A write that overwrites one it has not loses the copy;
    ///   one that steps aside leaves it for the next check. With capture off
    ///   there is no copy to lose, and the answer is yes.
    /// - Returns: the answer `write` gave.
    public func makeOwnWrite<Answer: Sendable>(
        _ write: @MainActor (_ hasSeen: @Sendable (Int) -> Bool) -> (changeCount: Int?, answer: Answer)
    ) async -> Answer {
        ownWrites += 1
        let last = lastChangeCount
        let (changeCount, answer) = await write { last == nil || $0 == last }
        ownWrites -= 1
        guard let changeCount, lastChangeCount != nil else { return answer }
        lastChangeCount = changeCount
        newestCapture = nil
        return answer
    }

    public func updateRules(_ rules: CaptureRules) {
        self.rules = rules
    }

    /// Whether a copy this watcher captured is still what the clipboard holds.
    public func isNewest(_ copy: ClipItem.ID) async -> Bool {
        guard let newestCapture, newestCapture.id == copy else { return false }
        return await source.changeCount() == newestCapture.changeCount
    }

    /// Consumes the origin of a captured copy with `id` for its intake.
    package func takeOwnWrite(_ id: ClipItem.ID) -> Bool {
        ownCopies.remove(id) != nil
    }

    /// One look at the clipboard — a notification's worth in push mode, a timer
    /// beat's worth when polling. Internal rather than private so a test can
    /// drive either loop a step at a time instead of racing a timer.
    ///
    /// Everything it asks suspends it, and one of Skrepka's own writes may be
    /// made meanwhile. It then gives up, having changed nothing but
    /// ``appsSeen``, so the next check decides with all this one learned.
    ///
    /// Samples apps even on steady ticks. A selection may have come from an
    /// excluded app seen at either endpoint or activated during the interval.
    /// When the sample includes an exclusion, checks the count again to
    /// reject any selection that landed during app sampling.
    /// Dates captures when the count is observed, before app lookup can suspend.
    func checkForChange() async {
        guard let last = lastChangeCount else { return }
        let current = await source.changeCount()
        let observedAt = Date()
        let (frontmost, activated) = await sourceProvider()
        appsSeen = appsSeen.union(activated).union([frontmost].compactMap(\.self))

        if let excluded = appsSeen.first(where: rules.excludedBundleIDs.contains) {
            let confirmed = await source.changeCount()
            guard settle(confirmed, after: last, frontmost: frontmost), confirmed != last else { return }
            emit(.rejectedExcludedApp(bundleID: excluded))
            return
        }
        guard isUndisturbed(since: last) else { return }
        guard current != last else {
            _ = settle(current, after: last, frontmost: frontmost)
            return
        }

        let read = await source.read(sourceBundleID: frontmost)
        guard await isCovered(current), settle(current, after: last, frontmost: frontmost) else { return }

        emit(read, observedChangeCount: current, observedAt: observedAt)
    }

    /// Delivers a read, preserving its origin and dating it no later than observation.
    /// - Parameters:
    ///   - read: The source's read result.
    ///   - changeCount: The selection identity observed before the read.
    ///   - observedAt: When the watcher saw the selection, before app lookup.
    private func emit(_ read: PasteboardRead, observedChangeCount changeCount: Int, observedAt: Date) {
        switch read {
        case .contents(let snapshot):
            emit(
                rules.decide(snapshotObserved(snapshot, noLaterThan: observedAt)),
                observedChangeCount: changeCount)
        case .ownWrite(let snapshot):
            let decision = rules.decide(snapshotObserved(snapshot, noLaterThan: observedAt))
            guard let item = decision.item else { return }
            ownCopies.insert(item.id)
            emit(decision, observedChangeCount: changeCount)
        case .unreadable:
            emit(.rejectedUnreadable)
        }
    }

    /// Bounds a read's timestamp while retaining earlier backend detection times.
    /// - Parameters:
    ///   - snapshot: The contents returned by the source.
    ///   - observedAt: The watcher's observation time before any app lookup suspension.
    /// - Returns: The same contents dated at the earlier detection boundary.
    private func snapshotObserved(
        _ snapshot: PasteboardSnapshot,
        noLaterThan observedAt: Date
    ) -> PasteboardSnapshot {
        PasteboardSnapshot(
            representations: snapshot.representations,
            declaredTypes: snapshot.declaredTypes,
            fileURLs: snapshot.fileURLs,
            sourceBundleID: snapshot.sourceBundleID,
            capturedAt: min(snapshot.capturedAt, observedAt)
        )
    }

    /// Whether what was just read is the change whose apps were sampled.
    ///
    /// An overwrite after sampling can have come from an activation still
    /// waiting for the next check. It matters only when apps are excluded.
    private func isCovered(_ changeCount: Int) async -> Bool {
        if rules.excludedBundleIDs.isEmpty { return true }
        return await source.changeCount() == changeCount
    }

    /// Whether neither one of Skrepka's own writes nor another check has got
    /// there since `last` was dealt with.
    private func isUndisturbed(since last: Int) -> Bool {
        ownWrites == 0 && lastChangeCount == last
    }

    /// Marks a change as dealt with and starts the next interval, in which
    /// `frontmost` is the only app seen so far.
    ///
    /// - Returns: false, with nothing marked, unless ``isUndisturbed(since:)``.
    private func settle(_ changeCount: Int, after last: Int, frontmost: String?) -> Bool {
        guard isUndisturbed(since: last) else { return false }
        if changeCount != last { newestCapture = nil }
        lastChangeCount = changeCount
        appsSeen = Set([frontmost].compactMap(\.self))
        return true
    }

    /// Delivers a decision and reports when it displaces one waiting in the stream.
    private func emit(_ decision: CaptureDecision, observedChangeCount: Int? = nil) {
        if let observedChangeCount, let item = decision.item {
            newestCapture = (item.id, observedChangeCount)
        }
        if case .dropped(let dropped) = continuation?.yield(decision) {
            if let item = dropped.item { ownCopies.remove(item.id) }
            SkrepkaLog.clipboard.notice("Skipped a clipboard decision because capture was busy.")
        }
    }
}
