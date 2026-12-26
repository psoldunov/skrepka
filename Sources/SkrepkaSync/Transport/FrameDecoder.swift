import Foundation
import NIOCore

/// NIO's streaming boundary over ``FrameCodec``.
///
/// The size cap is enforced **from the length prefix, before a single byte of
/// body is waited for or allocated**. A peer claiming a 4 GB body has sent four
/// bytes at that point, and this refuses on those four: reading `readableBytes`
/// first and the limit second would mean holding the connection open until 4 GB
/// arrived, which is the denial of service the cap exists to stop.
///
/// ``FrameCodec/decode(from:)`` re-checks the same limit. That duplication is
/// deliberate — the codec's check is what makes the codec safe in isolation,
/// and this one is what keeps the allocation from happening in NIO's buffer.
struct FrameDecoder: ByteToMessageDecoder {
    typealias InboundOut = Frame

    /// Determines the frame limit and whether a decode failure ends the connection.
    let policy: PinPolicy

    /// A pairing frame holds a handshake, a small certificate and a device name.
    private static let maximumPairingBodyBytes = 64 * 1024

    /// Reads one frame from the inbound buffer, checking pairing bodies before delivery.
    ///
    /// A frame of a type this build does not know is consumed and skipped: the
    /// stream is still on a boundary, and a peer speaking a newer protocol is one
    /// worth carrying on with. A length that cannot hold the type byte means the
    /// stream is off a boundary, with nothing to resynchronise against. The
    /// ceiling is added with `&+` for the reason `FrameCodec.decode` gives: the
    /// clamp pins at `UInt32.max`, and `+ 1` on a pinned maximum traps.
    ///
    /// - Parameters:
    ///   - context: The channel the decoded frame is fired on.
    ///   - buffer: The bytes received and not yet consumed.
    /// - Returns: Whether a frame was consumed or more bytes are needed.
    /// - Throws: ``FrameError`` when the stream cannot be read further.
    mutating func decode(context: ChannelHandlerContext, buffer: inout ByteBuffer) throws -> DecodingState {
        guard
            let declared = buffer.getInteger(
                at: buffer.readerIndex,
                endianness: .big,
                as: UInt32.self
            )
        else { return .needMoreData }

        guard declared >= 1 else { throw FrameError.truncated }

        let maximumBodyBytes =
            policy == .pairing ? Self.maximumPairingBodyBytes : SyncLimits.maximumFrameBodyBytes
        let ceiling = UInt32(clamping: maximumBodyBytes) &+ 1
        guard declared <= ceiling else {
            throw FrameError.bodyTooLarge(declaredBytes: Int(clamping: declared) - 1)
        }

        let frameBytes = FrameCodec.lengthPrefixBytes + Int(declared)
        guard buffer.readableBytes >= frameBytes else { return .needMoreData }
        guard let frameBody = buffer.readBytes(length: frameBytes) else { return .needMoreData }
        var frameData = Data(frameBody)

        do {
            guard let frame = try FrameCodec.decode(from: &frameData) else {
                throw FrameError.truncated
            }
            if policy == .pairing { _ = try FrameCodec.message(from: frame) }
            context.fireChannelRead(wrapInboundOut(frame))
        } catch FrameError.unknownMessageType {
            return .continue
        }
        return .continue
    }

}
