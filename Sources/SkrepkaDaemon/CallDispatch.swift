import Foundation

/// Runs waiting calls independently and preserves each client's quick-call order.
actor CallDispatch<Call: Sendable> {
    private var ordered: [String: (id: UUID, task: Task<Void, Never>)] = [:]
    private var running: [UUID: Task<Void, Never>] = [:]

    /// Schedules `call` for `receiver`, following earlier calls with the same key.
    /// A nil key permits the call to wait without blocking later calls.
    func receive(
        _ call: Call,
        orderedAs key: String?,
        receiver: @escaping @Sendable (Call) async -> Void
    ) {
        let id = UUID()
        let previous = key.flatMap { ordered[$0]?.task }
        let task = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await receiver(call)
            finished(id, key: key)
        }
        running[id] = task
        if let key { ordered[key] = (id, task) }
    }

    /// Waits for the quick calls scheduled before this invocation to finish.
    func drainOrdered() async {
        let tasks = ordered.values.map(\.task)
        for task in tasks { await task.value }
    }

    /// Cancels outstanding handlers when their service is unexported.
    func stop() {
        for task in running.values { task.cancel() }
        running = [:]
        ordered = [:]
    }

    /// Releases the task for `id` and its order key if nothing newer uses it.
    private func finished(_ id: UUID, key: String?) {
        running[id] = nil
        if let key, ordered[key]?.id == id { ordered[key] = nil }
    }
}
