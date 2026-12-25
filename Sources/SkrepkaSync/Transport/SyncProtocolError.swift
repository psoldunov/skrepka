import Foundation

/// A peer that is speaking the protocol wrongly, as opposed to one that is
/// speaking it and being refused.
enum SyncProtocolError: Error, Sendable, Hashable, CustomStringConvertible {
    /// The peer went away where an answer was required.
    case connectionClosed

    /// The connection ended without the peer's side of the goodbye, so it may
    /// have sent something that never arrived.
    case closeUnanswered

    /// An index did not fit within the allowed number of pages.
    case indexOfferTooLarge

    /// A single entry could not fit in an index page.
    case indexEntryTooLarge

    case unexpectedMessage(expected: SyncMessageType, got: SyncMessageType)

    /// A `payloadChunk` that does not continue where the last one stopped.
    ///
    /// Refused rather than reordered: chunks are requested one at a time by
    /// offset, so a mismatch means the two ends disagree about what is being
    /// fetched, and stitching the bytes together anyway would produce a
    /// payload whose hash is nobody's.
    case payloadOutOfOrder(expected: Int64, got: Int64)

    /// A payload that grew past ``SyncLimits/maximumPayloadBytes`` across
    /// chunks. Each chunk is inside the frame limit; their sum need not be.
    case payloadTooLarge(bytes: Int)

    var description: String {
        switch self {
        case .connectionClosed:
            "the peer closed the connection before answering"
        case .closeUnanswered:
            "the peer stopped answering"
        case .indexOfferTooLarge:
            "the index exceeds the \(SyncLimits.maximumIndexPages) page limit"
        case .indexEntryTooLarge:
            "an index entry exceeds the frame budget"
        case .unexpectedMessage(let expected, let got):
            "expected \(expected) and the peer sent \(got)"
        case .payloadOutOfOrder(let expected, let got):
            "expected a chunk at offset \(expected) and the peer sent one at \(got)"
        case .payloadTooLarge(let bytes):
            "payload reached \(bytes) bytes, over the \(SyncLimits.maximumPayloadBytes) limit"
        }
    }
}
