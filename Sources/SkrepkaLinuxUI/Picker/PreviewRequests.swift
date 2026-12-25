import SkrepkaIPC

/// Which rows' pictures the picker has asked the daemon for, and which of those
/// to ask for again.
///
/// Each picture is asked for once, not once per redraw: the list redraws on
/// every keystroke of a search, and a picture can be sixteen megabytes of
/// base64 on the session bus. Past that, it depends on the answer:
///
/// - **Decoded.** Forgotten here: ``ThumbnailCache`` holds it, and the picker
///   checks the cache first. When the cache evicts it to make room, the row is
///   asked for again the next time it is in view, rather than showing its
///   placeholder for good.
/// - **No picture.** A picture file read off disk can be missing for a while —
///   on a drive not mounted yet, or moved and moved back — and a daemon that
///   could not be reached may be reachable next time. Asked for again when the
///   picker next opens, which is when somebody is looking, and at most once an
///   opening.
/// - **Bytes that would not decode.** Never asked for again: the same bytes
///   meet the same GdkPixbuf loaders, which do not change while the process
///   runs. A WebP on a desktop with no WebP loader is the case this is for.
///
/// A request still waiting for its answer stays waiting across a reopening,
/// rather than being sent a second time: `PickerLink` answers every request
/// exactly once, in the order they were made, so one request per picture is
/// ever outstanding and an answer always belongs to the request it follows.
///
/// Pure, so the policy is tested without a daemon or a display.
struct PreviewRequests: Equatable {
    /// What an answer came to, as far as asking again is concerned.
    enum Answer: Equatable {
        case decoded
        case undecodable
        case noPicture

        /// `document`'s outcome, given whether its bytes decoded. Judged by
        /// the encoded field rather than `bytes`, which would decode sixteen
        /// megabytes of base64 a second time to learn that it is there.
        init(_ document: PreviewDocument, decoded: Bool) {
            self = decoded ? .decoded : (document.data == nil ? .noPicture : .undecodable)
        }
    }

    /// Asked for, and not answered yet.
    private(set) var pending: Set<String> = []
    /// Answered with no picture — to be asked for again at the next opening.
    private(set) var unanswered: Set<String> = []
    /// Answered with bytes no loader here can decode.
    private(set) var undecodable: Set<String> = []

    /// Rows past either edge of the view whose pictures are fetched before they
    /// scroll into it.
    private static let lead = 6
    /// The most pictures asked for at once. `PickerLink` answers one call at a
    /// time, so a search typed after a fling down the list waits behind no more
    /// than these, and rows that flew past are never asked for.
    private static let maximumPending = 6

    /// The pictures to ask the daemon for next: those of the rows in view, then
    /// of the few after them and before them.
    ///
    /// - Parameters:
    ///   - documents: The rows of the list, in order.
    ///   - view: Which of them are in view.
    ///   - isCached: Whether the picture with a key is already decoded.
    /// - Returns: Pictures not asked for yet, the most wanted first.
    func next(
        for documents: [ClipDocument], inView view: Range<Int>, isCached: (String) -> Bool
    ) -> [PreviewTarget] {
        let after = view.upperBound..<(view.upperBound + Self.lead)
        let before = ((view.lowerBound - Self.lead)..<view.lowerBound).reversed()
        let wanted = (Array(view) + Array(after) + before)
            .filter(documents.indices.contains)
            .flatMap { PreviewTarget.pictures(of: documents[$0]) }
            .filter { needsAsking($0.key) && !isCached($0.key) }
        return Array(wanted.prefix(max(0, Self.maximumPending - pending.count)))
    }

    /// The pictures a row draws out of its `targets`.
    ///
    /// Those behind one still on its way are held back: drawing them would
    /// reshuffle a stack when it arrives, as the answers come in any order. One
    /// that failed is never coming, so those behind it close the gap.
    ///
    /// - Parameters:
    ///   - targets: The row's pictures, front first.
    ///   - cached: The decoded picture with a key.
    /// - Returns: The decoded pictures to draw, front first.
    func drawable<Picture>(_ targets: [PreviewTarget], cached: (String) -> Picture?) -> [Picture] {
        let answers = targets.map { (picture: cached($0.key), hasFailed: hasFailed($0.key)) }
        return answers.prefix { $0.picture != nil || $0.hasFailed }.compactMap(\.picture)
    }

    /// Whether `hash` should be asked for now. This says nothing about a picture
    /// that is already decoded.
    private func needsAsking(_ hash: String) -> Bool {
        !pending.contains(hash) && !unanswered.contains(hash) && !undecodable.contains(hash)
    }

    /// Whether `hash` was answered without a picture and is not due to be asked
    /// for again before the next opening, if ever.
    ///
    /// - Parameter hash: The picture's key.
    /// - Returns: False while it is unasked, pending or decoded.
    func hasFailed(_ hash: String) -> Bool {
        unanswered.contains(hash) || undecodable.contains(hash)
    }

    /// These requests, with `hash` asked for.
    func asking(_ hash: String) -> PreviewRequests {
        PreviewRequests(pending: pending.union([hash]), unanswered: unanswered, undecodable: undecodable)
    }

    /// These requests, with `hash` answered.
    func answered(_ hash: String, _ answer: Answer) -> PreviewRequests {
        PreviewRequests(
            pending: pending.subtracting([hash]),
            unanswered: answer == .noPicture ? unanswered.union([hash]) : unanswered,
            undecodable: answer == .undecodable ? undecodable.union([hash]) : undecodable
        )
    }

    /// These requests as the picker opens again: everything answered without a
    /// picture may be asked for afresh.
    func reopened() -> PreviewRequests {
        PreviewRequests(pending: pending, unanswered: [], undecodable: undecodable)
    }
}
