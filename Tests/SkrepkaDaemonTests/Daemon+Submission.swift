import SkrepkaIPC

@testable import SkrepkaDaemon

extension Daemon {
    /// Submits a copy expected to create a history row and waits for its storage notification.
    /// - Parameter request: The clipboard representations and privacy hints to submit.
    /// - Returns: The submission reply, after a history change if the copy was accepted.
    func submitAndWaitForHistory(_ request: SubmitRequest) async -> ActionDocument {
        let changes = await historyChanges()
        let answer = await submit(request)
        guard answer.ok else { return answer }
        for await _ in changes { break }
        return answer
    }
}
