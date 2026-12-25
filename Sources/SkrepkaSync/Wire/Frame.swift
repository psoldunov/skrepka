import Foundation

/// One framed message as it sat on the wire: the type byte, and the CBOR body
/// that followed it.
///
/// Separate from ``SyncMessage`` because the two failures are different. A
/// frame whose type this build does not recognise is still a well-formed frame,
/// and knowing where it ended is what lets the stream carry on to the next one.
struct Frame: Sendable, Hashable {
    let type: SyncMessageType
    /// The CBOR body, without the length prefix or the type byte.
    let body: Data
}
