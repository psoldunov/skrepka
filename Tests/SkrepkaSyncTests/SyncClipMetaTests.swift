import Foundation
import Testing

@testable import SkrepkaSync

/// Sync metadata normalisation, wire compatibility and combining.
@Suite("Sync clip metadata")
struct SyncClipMetaTests {
    /// Checks that an out-of-range wire count leaves the rest of the metadata intact.
    @Test(
        "Out-of-range wire file counts stay unknown",
        arguments: [
            CBORValue.integer(-1), .integer(0), .integer(1_000_001), .unsigned(.max), .negative(.max),
        ]
    )
    func decodesOutOfRangeWireFileCount(_ count: CBORValue) throws {
        let frame = try fileMetaFrame(count)
        #expect(try FrameCodec.message(from: frame) == .itemMeta(fileMeta()))
    }

    /// Checks that a noninteger count is still a wire shape error.
    @Test("Rejects a noninteger file count on the wire")
    func rejectsNonintegerWireFileCount() throws {
        let frame = try fileMetaFrame(.text("2"))
        #expect(throws: FrameError.self) { try FrameCodec.message(from: frame) }
    }

    @Test("An absent or null file count stays unknown", arguments: [nil, CBORValue.null])
    func decodesUnknownFileCount(_ count: CBORValue?) throws {
        let frame = try fileMetaFrame(count)
        #expect(try FrameCodec.message(from: frame) == .itemMeta(fileMeta()))
    }

    @Test("File counts survive the wire round trip", arguments: [1, 2, 1001])
    func roundTripsFileCount(_ count: Int) throws {
        let meta = fileMeta(count)
        #expect(meta.fileCount == count)
        let message = SyncMessage.itemMeta(meta)
        var buffer = try FrameCodec.encode(message)
        #expect(try FrameCodec.decodeMessage(from: &buffer) == message)
    }

    @Test("Local counts outside the wire range stay unknown", arguments: [-1, 0, 1_000_001])
    func omitsOutOfRangeLocalCounts(_ count: Int) {
        #expect(fileMeta(count).fileCount == nil)
    }

    @Test("Combining differing file counts is commutative")
    func combinesFileCounts() {
        let unknown = fileMeta()
        let known = fileMeta(2)
        let conflicting = fileMeta(3)

        #expect(unknown.combining(known) == known)
        #expect(known.combining(unknown) == known)
        #expect(known.combining(conflicting) == conflicting.combining(known))
    }

    @Test("Withholding file bytes preserves the selection count")
    func preservesFileCountWhenWithholdingBundle() {
        let bundle = RepresentationDescriptor(
            key: RepresentationKey(canonical: FileBundle.canonicalKey),
            byteCount: 1
        )
        let filtered = CapabilityFilter.none.meta(fileMeta(2, representations: [bundle]))
        #expect(filtered.representations.isEmpty)
        #expect(filtered.fileCount == 2)
    }

    @Test("Attributing the clip to its sender preserves the selection count")
    func preservesFileCountWhenAttributingOrigin() {
        let attributed = fileMeta(2).attributingInboundOrigin(
            local: SyncFixtures.deviceA,
            sender: SyncFixtures.deviceB
        )
        #expect(attributed.originDeviceID == SyncFixtures.deviceB)
        #expect(attributed.fileCount == 2)
    }

    /// Builds a file metadata frame with the raw count field, or omits the field for nil.
    private func fileMetaFrame(_ count: CBORValue?) throws -> Frame {
        guard case .map(let fields) = SyncModelCoding.value(fileMeta()) else {
            throw CBORError.unexpectedShape("expected a metadata map")
        }
        let otherFields = fields.filter { $0.key != .text("fileCount") }
        let countField = count.map { [CBORValue.text("fileCount"): $0] } ?? [:]
        let payload = CBORValue.map(otherFields.merging(countField) { _, new in new })
        let body = try CBOREncoder.encode(.map(fields: ["meta": payload]))
        return Frame(type: .itemMeta, body: body)
    }

    /// Builds file metadata with the given selection count and advertised representations.
    private func fileMeta(
        _ count: Int? = nil,
        representations: [RepresentationDescriptor] = []
    ) -> SyncClipMeta {
        SyncClipMeta(
            contentHash: SyncFixtures.wireHash("aa"),
            kind: "file",
            preview: "sample",
            createdAt: SyncFixtures.epoch,
            isPinned: SyncFixtures.pin(false),
            originDeviceID: SyncFixtures.deviceA,
            representations: representations,
            fileCount: count
        )
    }

    /// Cutting a preview mid-scalar would produce a `String` that is not valid
    /// UTF-8, which is a decode failure on the far end rather than a shorter
    /// preview — so the cap lands on a character boundary.
    @Test("A preview is capped at the byte limit, on a character boundary")
    func capsThePreviewOnACharacterBoundary() {
        // Four bytes each, so the limit falls mid-character however it divides.
        let long = String(repeating: "😀", count: SyncLimits.previewByteLimit)
        let meta = SyncFixtures.meta("aa", preview: long)

        #expect(meta.preview.utf8.count <= SyncLimits.previewByteLimit)
        #expect(meta.preview.utf8.count > SyncLimits.previewByteLimit - 4)
        #expect(long.hasPrefix(meta.preview))
        // Still valid UTF-8 after the cut, which is what the boundary buys.
        #expect(String(data: Data(meta.preview.utf8), encoding: .utf8) == meta.preview)

        let short = "already short"
        #expect(SyncFixtures.meta("bb", preview: short).preview == short)
    }

    @Test("createdAt is held at wire precision")
    func normalisesCreatedAt() {
        let ragged = SyncFixtures.epoch.addingTimeInterval(0.000_4)
        let meta = SyncClipMeta(
            contentHash: "aa",
            kind: "text",
            preview: "x",
            createdAt: ragged,
            isPinned: SyncFixtures.pin(false),
            originDeviceID: SyncFixtures.deviceA
        )
        #expect(meta.createdAt == SyncFixtures.epoch)
    }

    /// Sorted on the way in, so two peers describing one item produce the same
    /// bytes — which is what the deterministic encoding depends on.
    @Test("Representations are sorted however they were listed")
    func sortsRepresentations() {
        let png = RepresentationDescriptor(
            key: RepresentationKey(canonical: "image/png"),
            byteCount: 2
        )
        let text = RepresentationDescriptor(
            key: RepresentationKey(canonical: "text/plain;charset=utf-8"),
            byteCount: 1
        )
        let forwards = SyncFixtures.meta("aa", representations: [png, text])
        let backwards = SyncFixtures.meta("aa", representations: [text, png])
        #expect(forwards.representations == [png, text])
        #expect(forwards == backwards)
    }

    /// The fold the engine uses for duplicate offers: `createdAt` by maximum,
    /// the pin by its register, everything else from one deterministically
    /// chosen side.
    @Test("Combining two descriptions of one item is commutative")
    func combiningIsCommutative() {
        let early = SyncFixtures.meta(
            "aa",
            createdAt: 10,
            pinned: SyncFixtures.pin(true, at: 30),
            origin: SyncFixtures.deviceA,
            preview: "one"
        )
        let late = SyncFixtures.meta(
            "aa",
            createdAt: 40,
            pinned: SyncFixtures.pin(false, at: 5, by: SyncFixtures.deviceB),
            origin: SyncFixtures.deviceB,
            preview: "two"
        )

        let forwards = early.combining(late)
        #expect(forwards == late.combining(early))
        #expect(forwards.createdAt == late.createdAt)
        #expect(forwards.isPinned == early.isPinned)
        #expect(forwards.contentHash == "aa")
    }

    /// The case `(originDeviceID, createdAt)` cannot separate. Two peers can
    /// hold the same content, recorded by the same device at the same instant,
    /// and still describe it differently — a representation list is a claim
    /// about what its owner can serve, so the Linux peer's is legitimately the
    /// shorter. A `>=` on that pair alone answers true in both directions here,
    /// and every field taken from the chosen side would then depend on which
    /// argument the caller wrote first.
    @Test("Combining is commutative when the origin and the instant both match")
    func combiningBreaksAnEqualKey() {
        let text = RepresentationDescriptor(
            key: RepresentationKey(canonical: "text/plain;charset=utf-8"),
            byteCount: 6
        )
        let pdf = RepresentationDescriptor(
            key: RepresentationKey(canonical: "application/pdf"),
            byteCount: 4096
        )
        let rich = SyncFixtures.meta("aa", createdAt: 10, representations: [text, pdf])
        let plain = SyncFixtures.meta("aa", createdAt: 10, representations: [text])

        #expect(rich.combining(plain) == plain.combining(rich))
        // Idempotent too, which the tie-break must not break either.
        #expect(rich.combining(rich) == rich)
        #expect(plain.combining(plain) == plain)
    }

    /// The tie-break reaches every field taken wholesale, not only the list of
    /// representations, and a preview that happens to contain the characters
    /// the key is built from cannot collide with a different pair of fields.
    @Test("An equal key is broken by the remaining fields, separators and all")
    func tieBreakCoversEveryAdoptedField() {
        let awkward = SyncFixtures.meta("aa", createdAt: 10, preview: "6:sample3:x")
        let plain = SyncFixtures.meta("aa", createdAt: 10, preview: "sample")
        #expect(awkward.combining(plain) == plain.combining(awkward))

        let named = SyncFixtures.meta("aa", createdAt: 10, kind: "image")
        #expect(named.combining(plain) == plain.combining(named))
    }
}
