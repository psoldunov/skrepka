import Foundation
import SkrepkaCore
import SkrepkaSync
import Testing

/// The wire's size limits, checked against each other and against capture's
/// default.
@Suite("Sync limits")
struct SyncLimitsTests {

    /// A `CaptureRules()` built with no arguments is bounded by the same limit
    /// the wire is.
    @Test("A default CaptureRules uses that same ceiling")
    func defaultRulesUseTheSameCeiling() {
        #expect(CaptureRules().maximumItemBytes == SyncLimits.maximumPayloadBytes)
    }

    /// A frame has to be able to carry a maximum-sized payload plus the
    /// metadata wrapped around it, or the largest legal item could never cross.
    @Test("A frame body can hold a maximum payload and its metadata")
    func frameBodyExceedsThePayloadCeiling() {
        #expect(SyncLimits.maximumFrameBodyBytes > SyncLimits.maximumPayloadBytes)
        #expect(SyncLimits.payloadChunkBytes < SyncLimits.maximumPayloadBytes)
        #expect(SyncLimits.previewByteLimit < SyncLimits.payloadChunkBytes)
    }
}
