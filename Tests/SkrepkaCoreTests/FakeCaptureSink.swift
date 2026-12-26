import Foundation

@testable import SkrepkaCore

/// Records what the intake asked for, in order, and can hold one store call open.
actor FakeCaptureSink: CaptureSink {
    enum Event: Equatable {
        case noted, refused, own
        case stored(String)
        case offered(String)
    }

    private(set) var events: [Event] = []
    private(set) var stored: [ClipItem] = []
    /// The copies stored without a look at their files.
    private(set) var unread: [String] = []
    private var limit = 0
    private var limitReadsBeforeHold: Int?
    let readGate = CheckGate()

    var fileLimit: Int {
        get async {
            if let remaining = limitReadsBeforeHold {
                limitReadsBeforeHold = remaining > 0 ? remaining - 1 : nil
                if remaining == 0 { await readGate.enter() }
            }
            return limit
        }
    }

    /// Suspends the next file read after its capture-time limit lookup.
    func holdNextRead() { limitReadsBeforeHold = 1 }
    let gate = CheckGate()
    private var held: String?
    private var isFailing = false

    /// Suspends preparation for the copy named `name` until the gate opens.
    func hold(_ name: String) { held = name }
    /// Makes subsequent storage attempts fail.
    func failStoring() { isFailing = true }
    /// Sets the permitted file bytes to `limit`.
    /// - Parameter limit: The file byte budget.
    func keepFiles(upTo limit: Int) { self.limit = limit }

    /// Notes a real copy of the supplied content hash and returns a fresh offer ticket.
    func noteCopy(_: String) -> UUID {
        events.append(.noted)
        return UUID()
    }

    /// Records that capture refused a clipboard change.
    func noteRefusedCopy() { events.append(.refused) }

    /// Notes an own copy of the supplied content hash and returns a fresh offer ticket.
    func noteOwnCopy(_: String) -> UUID {
        events.append(.own)
        return UUID()
    }

    /// Records a copy after preparation.
    /// - Parameter item: The accepted copy.
    /// - Returns: The stored copy, or nil on failure.
    func record(_ item: ClipItem) async -> ClipItem? {
        if item.text == held { await gate.enter() }
        guard !isFailing else { return nil }
        events.append(.stored(item.text))
        stored.append(item)
        return item
    }

    /// Stores `item` without reading its files and returns its stored form or nil on failure.
    func recordUnread(_ item: ClipItem) async -> ClipItem? {
        unread.append(item.text)
        return await record(item)
    }

    /// Records an offer of `item` using the supplied ticket.
    func offer(_ item: ClipItem, ticket _: UUID) { events.append(.offered(item.text)) }
}
