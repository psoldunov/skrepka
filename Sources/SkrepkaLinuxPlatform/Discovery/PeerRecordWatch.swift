import Foundation
import SkrepkaSync

/// Tracks the TXT records Avahi still holds, including records reused during a cache flush.
struct PeerRecordWatch: Sendable, Hashable {
    enum Outcome: Sendable, Hashable {
        case unchanged
        case changed(PeerAdvertisement)
        case unreadable(AdvertisementError)
    }

    /// One cache entry; identical bytes on another interface expire independently.
    struct Record: Sendable, Hashable {
        let rdata: [UInt8]
        // periphery:ignore - read by the synthesized Hashable, which keeps equal bytes on two interfaces apart
        let interfaceIndex: Int32
        // periphery:ignore - read by the synthesized Hashable, which keeps IPv4 and IPv6 reports apart
        let networkProtocol: Int32
    }

    let peer: DiscoveredPeer
    let current: [UInt8]?
    let reported: PeerAdvertisement?
    let records: [Record]

    /// Creates a watch for a peer, optionally preserving its cache entries and last report.
    init(
        peer: DiscoveredPeer,
        current: [UInt8]? = nil,
        reported: PeerAdvertisement? = nil,
        records: [Record] = []
    ) {
        self.peer = peer
        self.current = current
        self.reported = reported
        self.records = records
    }

    /// Adds the bytes reported on an interface and protocol, returning any new advertisement.
    func arriving(
        _ rdata: [UInt8], on interfaceIndex: Int32 = 0, protocol networkProtocol: Int32 = 0
    ) -> (watch: PeerRecordWatch, outcome: Outcome) {
        let record = Record(rdata: rdata, interfaceIndex: interfaceIndex, networkProtocol: networkProtocol)
        guard !records.contains(record) else { return (self, .unchanged) }
        return reading(rdata, records: records + [record])
    }

    /// Removes one cache entry and restores a surviving record if the latest one expired.
    /// Avahi refreshes identical cached bytes without ItemNew, so a quick reversal
    /// can be reported only by removal of the intermediate record.
    func leaving(
        _ rdata: [UInt8], on interfaceIndex: Int32 = 0, protocol networkProtocol: Int32 = 0
    ) -> PeerRecordWatch {
        let record = Record(rdata: rdata, interfaceIndex: interfaceIndex, networkProtocol: networkProtocol)
        let standing = records.filter { $0 != record }
        if rdata == current, !standing.contains(where: { $0.rdata == rdata }) {
            if let last = standing.last { return reading(last.rdata, records: standing).watch }
            return PeerRecordWatch(peer: peer, reported: reported, records: standing)
        }
        return PeerRecordWatch(peer: peer, current: current, reported: reported, records: standing)
    }

    /// Decodes bytes from standing records, preserving the last readable advertisement on failure.
    private func reading(
        _ rdata: [UInt8], records: [Record]
    ) -> (watch: PeerRecordWatch, outcome: Outcome) {
        let advertisement: PeerAdvertisement
        do {
            advertisement = try PeerAdvertisement(dnsSDWireFormat: Data(rdata))
        } catch {
            let reason = (error as? AdvertisementError) ?? .malformedRecord(reason: "\(error)")
            let next = PeerRecordWatch(peer: peer, current: rdata, reported: reported, records: records)
            return (next, .unreadable(reason))
        }
        let next = PeerRecordWatch(peer: peer, current: rdata, reported: advertisement, records: records)
        return (next, advertisement == reported ? .unchanged : .changed(advertisement))
    }

    /// Returns this peer carrying a changed advertisement.
    func changedPeer(_ advertisement: PeerAdvertisement) -> DiscoveredPeer {
        DiscoveredPeer(
            instanceName: peer.instanceName,
            serviceType: peer.serviceType,
            domain: peer.domain,
            interfaceIndex: peer.interfaceIndex,
            advertisement: .read(advertisement)
        )
    }
}
