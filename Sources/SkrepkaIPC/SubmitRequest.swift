import Foundation

/// A clip a client observed and the daemon could not.
///
/// **This exists for GNOME.** Mutter implements no data-control protocol, so on
/// a GNOME Wayland session the daemon's `SessionProbe` finds nothing to watch
/// and capture is dead. The Phase 8 Shell extension runs *inside* the
/// compositor, where it can see a copy happen, and this is how it hands one
/// over. Nothing else should call it: a client that submits what the daemon can
/// already see records every copy twice.
///
/// Designing it now rather than with the extension is the phase plan's own
/// instruction, and the reason is that the extension ships through a review
/// queue — an interface retrofitted around a JavaScript client written later is
/// one the daemon cannot change afterwards.
public struct SubmitRequest: SkrepkaDocument, Hashable {
    public let version: UInt32

    /// Canonical media type to bytes, base64-encoded.
    ///
    /// Base64 because this is a JSON document, and the alternative — a D-Bus
    /// `a{say}` — is the typed-container shape ``SkrepkaInterface`` explains
    /// why this interface does not use. It costs a third in size on a payload
    /// that is already bounded by ``sizeLimit``.
    ///
    /// Keys are the same canonical MIME strings the sync wire uses, so an
    /// extension that reads `text/plain;charset=utf-8` off the clipboard writes
    /// exactly that here.
    ///
    /// Empty when the content is not being handed over: it is concealed, or
    /// the client could not read it. The daemon records nothing, but a copy was
    /// made, and it has to win over whatever a peer pushed before it.
    public let representations: [String: String]

    /// What put it on the clipboard, where the client can say. Used for the
    /// user's exclusion list, so an extension that can name the source app
    /// makes exclusions work on GNOME too.
    public let sourceApplication: String?

    /// Whether the client believes this content is a password or otherwise
    /// concealed — the `x-kde-passwordManagerHint` and
    /// `org.nspasteboard.ConcealedType` cases.
    ///
    /// Believed and never overridden downward: the daemon applies its own
    /// privacy rules as well, and a client that says `true` is obeyed. D-7 puts
    /// concealed content nowhere near the wire, and a client is closer to the
    /// evidence than the daemon is here.
    public let isConcealed: Bool

    /// When the client saw the copy, in seconds since 1970, or nil from a
    /// client that does not say. Judged by ``captureDate(arrivingAt:)``.
    public let capturedAt: Double?

    /// The largest submission the daemon accepts, in bytes, before base64.
    ///
    /// The same ceiling capture applies to what it reads itself
    /// (`CaptureRules.defaultMaximumItemBytes`), restated here so a client can
    /// refuse locally rather than encode 40 MB to be told no. A submission over
    /// it is refused rather than truncated.
    public static let sizeLimit = 32 * 1024 * 1024

    /// ``sizeLimit`` expressed in encoded bytes — the ceiling
    /// ``isWithinEncodedLimit`` measures against.
    ///
    /// Base64 is four output bytes per three input, so a payload that decodes
    /// to ``sizeLimit`` encodes to four thirds of it; the rounding and the
    /// spare four bytes cover the padding. Generous on purpose: this is a bound
    /// that must never refuse a submission the exact check would accept.
    public static let encodedSizeLimit = (sizeLimit + 2) / 3 * 4 + 4

    /// A submission as a client writes it.
    ///
    /// - Parameters:
    ///   - representations: Base64 bytes keyed by canonical media type.
    ///   - sourceApplication: The app that had focus, where known.
    ///   - isConcealed: Whether the content is secret.
    ///   - capturedAt: When the copy was seen, in seconds since 1970.
    ///   - version: The document version.
    public init(
        representations: [String: String],
        sourceApplication: String? = nil,
        isConcealed: Bool = false,
        capturedAt: Double? = nil,
        version: UInt32 = SkrepkaInterface.version
    ) {
        self.version = version
        self.representations = representations
        self.sourceApplication = sourceApplication
        self.isConcealed = isConcealed
        self.capturedAt = capturedAt
    }

    /// Reads a submission, treating a `capturedAt` of the wrong type as absent:
    /// the date is a refinement, and losing the copy over it would be worse than
    /// dating it on arrival.
    ///
    /// - Parameter decoder: The document being read.
    /// - Throws: `DecodingError` when any other member is missing or mistyped.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(UInt32.self, forKey: .version)
        representations = try container.decode([String: String].self, forKey: .representations)
        sourceApplication = try container.decodeIfPresent(String.self, forKey: .sourceApplication)
        isConcealed = try container.decode(Bool.self, forKey: .isConcealed)
        capturedAt = try? container.decodeIfPresent(Double.self, forKey: .capturedAt)
    }

    /// The date to record this copy under.
    ///
    /// - Parameter arrival: When the request reached the daemon.
    /// - Returns: The client's time when it is finite and positive, never later
    ///   than `arrival`; otherwise `arrival`.
    public func captureDate(arrivingAt arrival: Date) -> Date {
        guard let capturedAt, capturedAt.isFinite, capturedAt > 0 else { return arrival }
        return min(Date(timeIntervalSince1970: capturedAt), arrival)
    }

    /// Whether the encoded payload could possibly fit ``sizeLimit`` once
    /// decoded.
    ///
    /// Checked before ``decodedRepresentations()`` so a hostile caller cannot
    /// force the decode allocation it is meant to be refused for. Base64 is 4
    /// output bytes per 3 input, so the encoded length is a sound upper bound
    /// on the decoded one; this is deliberately generous rather than exact —
    /// the precise check still runs on the decoded bytes afterwards.
    ///
    /// Deliberately not folded into ``decodedRepresentations()``: nil there
    /// already means "not valid base64", and a value that meant two things
    /// would have the daemon report the wrong one of them.
    public var isWithinEncodedLimit: Bool {
        var total = 0
        for base64 in representations.values {
            // Reported rather than trapping: the sum is over lengths a caller
            // chose, and a CLI or daemon crashing on arithmetic is a worse
            // answer than the refusal this is computing.
            let (sum, overflow) = total.addingReportingOverflow(base64.utf8.count)
            if overflow { return false }
            total = sum
            if total > Self.encodedSizeLimit { return false }
        }
        return true
    }

    /// The decoded payload, or nil where a value was not base64.
    ///
    /// Nil rather than a partial dictionary: a submission with one unreadable
    /// representation is a client bug, and recording the other half would store
    /// a clip that pastes as something different from what was copied.
    public func decodedRepresentations() -> [String: Data]? {
        var decoded: [String: Data] = [:]
        for (type, base64) in representations {
            guard let bytes = Data(base64Encoded: base64) else { return nil }
            decoded[type] = bytes
        }
        return decoded
    }
}
