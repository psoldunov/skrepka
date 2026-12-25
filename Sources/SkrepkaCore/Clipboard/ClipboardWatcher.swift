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

    /// Identity of the last selection this watcher has already dealt with, or
    /// nil before the first look. Nil is what makes the first check establish a
    /// baseline instead of emitting whatever happened to be on the clipboard
    /// when Skrepka launched.
    private var lastChangeCount: Int?
    private var lastFrontmostBundleID: String?
    /// The last copy captured, until something else lands on the clipboard.
    private var newestCapture: (id: ClipItem.ID, changeCount: Int)?
    /// Whichever of the two loops ``start()`` chose. One property, because only
    /// one of them ever runs.
    private var watchTask: Task<Void, Never>?
    private var continuation: AsyncStream<CaptureDecision>.Continuation?
    private var rules: CaptureRules
    /// How many of Skrepka's own writes are being made right now.
    private var ownWrites = 0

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
        lastFrontmostBundleID = await sourceProvider().frontmost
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
        newestCapture = nil
    }

    /// Makes one of Skrepka's own writes to the clipboard, and never captures it.
    ///
    /// Only the change `write` names is skipped. A copy the user makes as soon
    /// as it returns is captured like any other.
    ///
    /// - Parameter write: writes the clipboard and returns the change count the
    ///   write left, nil when it wrote nothing, with whatever the caller wants
    ///   to know about it.
    /// - Returns: the answer `write` gave.
    public func makeOwnWrite<Answer: Sendable>(
        _ write: @MainActor () -> (changeCount: Int?, answer: Answer)
    ) async -> Answer {
        ownWrites += 1
        let (changeCount, answer) = await write()
        ownWrites -= 1
        guard let changeCount else { return answer }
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

    /// One look at the clipboard — a notification's worth in push mode, a timer
    /// beat's worth when polling. Internal rather than private so a test can
    /// drive either loop a step at a time instead of racing a timer.
    ///
    /// Rechecks the count after each suspension so one of Skrepka's own writes,
    /// made meanwhile, cannot be captured as a copy.
    /// Records a change before sampling the foreground app so overlapping
    /// checks cannot act on it twice.
    ///
    /// Samples apps even on steady ticks. A selection may have come from an
    /// excluded app seen at either endpoint or activated during the interval.
    /// When the sample includes an exclusion, checks the count again to
    /// reject any selection that landed during app sampling.
    func checkForChange() async {
        let previous = lastChangeCount
        let current = await source.changeCount()
        guard ownWrites == 0, lastChangeCount == previous else { return }
        guard let last = previous else {
            lastChangeCount = current
            return
        }
        lastChangeCount = current

        let (bundleID, activated) = await sourceProvider()
        let excluded = excludedApp(among: [bundleID, lastFrontmostBundleID], activated: activated)
        guard isStillCurrent(current) else { return handBack(current, to: last, excluded: excluded) }
        lastFrontmostBundleID = bundleID

        if let excluded {
            await rejectExcludedInterval(bundleID: excluded, sampledCount: current, previousCount: last)
            return
        }

        guard current != last else { return }
        newestCapture = nil
        let read = await source.read(sourceBundleID: bundleID)
        guard await canEmitRead(at: current) else { return handBack(current, to: last, excluded: excluded) }

        switch read {
        case .contents(let snapshot):
            emit(rules.decide(snapshot), observedChangeCount: current)
        case .unreadable:
            // Emitted rather than dropped. This is what a denied pasteboard
            // looks like, and swallowing it here is what made an unusable
            // install indistinguishable from an idle one.
            emit(.rejectedUnreadable)
        }
    }

    /// The excluded app a change may have come from: in front at either end of
    /// the interval, or activated during it.
    private func excludedApp(among endpoints: [String?], activated: Set<String>) -> String? {
        endpoints.compactMap { $0 }.first(where: rules.excludedBundleIDs.contains)
            ?? rules.excludedBundleIDs.first(where: activated.contains)
    }

    /// Leaves a change for the next check, unless another check or write has
    /// dealt with it: the write this one gave way to may step aside in turn.
    ///
    /// Never for a change an excluded app may have made. The app sample that
    /// says so is drained, so the next check would capture it.
    private func handBack(_ changeCount: Int, to previousCount: Int, excluded: String?) {
        if excluded == nil, lastChangeCount == changeCount { lastChangeCount = previousCount }
    }

    /// Checks that a read belongs to the clipboard count whose app activity was sampled.
    ///
    /// An overwrite after sampling can have come from an activation still
    /// waiting for the next poll. When exclusions are configured, only emit
    /// the read when the source still reports `changeCount`.
    private func canEmitRead(at changeCount: Int) async -> Bool {
        let confirmed = rules.excludedBundleIDs.isEmpty ? changeCount : await source.changeCount()
        return confirmed == changeCount && isStillCurrent(changeCount)
    }

    /// Rejects a changed selection after sampling an excluded bundle ID.
    ///
    /// Rechecks the count after the app sample to include copies that landed
    /// after `sampledCount`, provided no other check or write took over.
    /// A count equal to `previousCount` means the clipboard stayed steady.
    private func rejectExcludedInterval(bundleID: String, sampledCount: Int, previousCount: Int) async {
        let confirmed = await source.changeCount()
        guard isStillCurrent(sampledCount), confirmed != previousCount else { return }
        lastChangeCount = confirmed
        newestCapture = nil
        emit(.rejectedExcludedApp(bundleID: bundleID))
    }

    /// Delivers a decision and reports when it displaces one waiting in the stream.
    private func emit(_ decision: CaptureDecision, observedChangeCount: Int? = nil) {
        if let observedChangeCount, let item = decision.item {
            newestCapture = (item.id, observedChangeCount)
        }
        if case .dropped = continuation?.yield(decision) {
            SkrepkaLog.clipboard.notice("Skipped a clipboard decision because capture was busy.")
        }
    }

    /// Whether the change this check picked up is still the one to act on.
    ///
    /// False once Skrepka has begun a write of its own: the clipboard now holds
    /// something this check never read.
    private func isStillCurrent(_ changeCount: Int) -> Bool {
        ownWrites == 0 && lastChangeCount == changeCount
    }
}
