import SkrepkaRules

extension LivePushDefault {
    /// The default for one pair, and the only statement of design §3's rule:
    /// ``PeerPlatform/livePushDefaultsOn(local:remote:)`` answers from it.
    public static func between(local: PeerPlatform, remote: PeerPlatform) -> LivePushDefault {
        guard local != .unknown, remote != .unknown else { return .offForUnrecognisedPlatform }
        return local == .macos && remote == .macos ? .offBetweenAppleDevices : .on
    }
}
