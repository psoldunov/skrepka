import Foundation
import SkrepkaProbe
import SkrepkaTestSupport
import Testing

@testable import SkrepkaSync

/// Copies on one device reaching the clipboard of another, and only then.
@Suite("SyncSession live push", .temporaryFolders)
struct SyncSessionLivePushTests {
    private static let key = RepresentationKey(canonical: "text/plain;charset=utf-8")

    /// Two paired devices whose links are both up.
    private static func pairedDevices() async throws -> (alpha: SessionDevice, beta: SessionDevice) {
        let (alpha, beta) = try await twoDevices()
        try await alpha.pair(with: beta)
        try await alpha.whenSynced(with: beta)
        try await beta.whenSynced(with: alpha)
        return (alpha, beta)
    }

    /// Copies `letter`, `byteCount` times over, on `device`.
    @discardableResult
    private static func copy(
        _ letter: Character,
        byteCount: Int = 16,
        on device: SessionDevice
    ) async throws -> String {
        let hash = String(repeating: letter, count: 64)
        let payloads = [key: Data(repeating: 0x42, count: byteCount)]
        let ticket = await device.session.copied(hash)
        let meta = meta(hash, byteCount: byteCount, from: device.deviceID)
        _ = try await device.store.capture(meta, payloads: payloads)
        await ticket.offer { _ in (meta, payloads) }
        return hash
    }

    private static func meta(_ hash: String, byteCount: Int, from origin: SyncDeviceID) -> SyncClipMeta {
        let now = Date()
        return SyncClipMeta(
            contentHash: hash,
            kind: "text",
            preview: "copied",
            createdAt: now,
            isPinned: LWWRegister(value: false, timestamp: now, deviceID: origin),
            originDeviceID: origin,
            representations: [RepresentationDescriptor(key: key, byteCount: byteCount)]
        )
    }

    @Test("Copies reach the other clipboard in the order they were made, and do not come back")
    func pushes() async throws {
        let (alpha, beta) = try await Self.pairedDevices()
        var copies: [String] = []
        for letter in "abcdef" { copies.append(try await Self.copy(letter, on: alpha)) }
        try await beta.clipboard.received(copies[5])
        let written = await beta.clipboard.written
        #expect(written == copies.filter(written.contains))
        #expect(await beta.session.state.peer(alpha.deviceID)?.activity.received ?? 0 >= copies.count)

        try await Self.copy("f", on: beta)
        let answer = try await Self.copy("0", on: beta)
        try await alpha.clipboard.received(answer)
        #expect(await alpha.clipboard.written == [answer])
    }

    @Test("A push too large to carry its bytes is fetched and written")
    func fetches() async throws {
        let (alpha, beta) = try await Self.pairedDevices()
        let hash = try await Self.copy("a", byteCount: SyncLimits.livePushInlineLimit + 1, on: alpha)
        try await beta.clipboard.received(hash)
    }

    @Test("A copy made while a push is being prepared wins")
    func localCopyWins() async throws {
        let (alpha, beta) = try await Self.pairedDevices()
        await beta.clipboard.whilePreparing { [session = beta.session] meta in
            if meta.contentHash.hasPrefix("a") { await session.copied(nil) }
        }
        try await Self.copy("a", on: alpha)
        let later = try await Self.copy("b", on: alpha)
        try await beta.clipboard.received(later)
        #expect(await beta.clipboard.written == [later])
    }

    @Test("A push still being prepared when sync goes off is not written")
    func offWins() async throws {
        let (alpha, beta) = try await Self.pairedDevices()
        let preparing = Checkpoint()
        await beta.clipboard.whilePreparing { _ in await preparing.pass() }
        try await Self.copy("a", on: alpha)
        await preparing.reached()
        try await beta.session.setEnabled(false)
        await preparing.open()
        try await beta.session.setEnabled(true)
        try await beta.whenSynced(with: alpha)
        #expect(await beta.clipboard.written.isEmpty)
    }

    @Test("An offer does not wait behind the session's own work")
    func offersOvertake() async throws {
        let (alpha, beta) = try await Self.pairedDevices()
        let busy = Checkpoint()
        await alpha.trust.holdChoices(at: busy)
        async let choice = alpha.session.setLivePush(.on, for: beta.deviceID)
        await busy.reached()
        let hash = try await Self.copy("a", on: alpha)
        try await beta.clipboard.received(hash)
        await busy.open()
        _ = try await choice
    }

    @Test("A peer live push is off for is not even described the copy")
    func respectsTheSwitch() async throws {
        let (alpha, beta) = try await Self.pairedDevices()
        #expect(try await alpha.session.setLivePush(.off, for: beta.deviceID).isOn == false)
        let ticket = await alpha.session.copied("copy")
        await ticket.offer { _ in
            Issue.record("described a copy nobody takes")
            return nil
        }
    }

    @Test("A copy overtaken by a newer one is not offered")
    func dropsAStaleTicket() async throws {
        let (alpha, beta) = try await Self.pairedDevices()
        let stale = String(repeating: "a", count: 64)
        let ticket = await alpha.session.copied(stale)
        let newer = try await Self.copy("b", on: alpha)
        await ticket.offer { origin in
            (Self.meta(stale, byteCount: 1, from: origin), [Self.key: Data([1])])
        }
        try await beta.clipboard.received(newer)
        let last = try await Self.copy("c", on: alpha)
        try await beta.clipboard.received(last)
        #expect(await beta.clipboard.written == [newer, last])
    }
}
