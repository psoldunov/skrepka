#if canImport(Network) && canImport(dnssd)
    import Network
    import Testing

    @testable import SkrepkaSync

    @Suite("Bonjour browse recovery")
    struct BonjourBrowseRecoveryTests {
        /// A recovered browser replays unchanged results after ready, even without a result delta.
        @Test("ready announces every current peer again")
        func readyReplaysCurrentPeers() async {
            let peer = DiscoveredPeer(
                instanceName: "peer",
                serviceType: ServiceDescriptor.serviceType,
                domain: "local.",
                interfaceIndex: nil,
                advertisement: .unread)
            let (events, sink) = AsyncStream<DiscoveryEvent>.makeStream()
            BonjourDiscovery.report(.waiting(.posix(.ENETDOWN)), currentPeers: [peer], to: sink)
            BonjourDiscovery.report(.ready, currentPeers: [peer], to: sink)
            sink.finish()
            let received = await events.reduce(into: []) { $0.append($1) }
            #expect(received.count == 3)
            #expect(Array(received.dropFirst()) == [.ready, .appeared(peer)])
        }
    }
#endif
