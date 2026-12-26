/// What this device's own connection to a paired one is doing.
public enum LinkStatus: Sendable, Hashable {
    /// Nothing has been tried yet, or sync is off.
    case idle
    case connecting
    case up
    case failed(LinkFailure)
}

/// On the wire, `{"state":"failed","failure":"noAnswer"}`. A word a newer
/// daemon invented reads as the nearest thing this build knows, because one
/// unreadable peer would otherwise fail the whole document.
extension LinkStatus: Codable {
    private enum CodingKeys: String, CodingKey {
        case state, failure
    }

    private enum State: String {
        case idle, connecting, up, failed
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch State(rawValue: try container.decode(String.self, forKey: .state)) {
        case .idle, nil: self = .idle
        case .connecting: self = .connecting
        case .up: self = .up
        case .failed:
            let failure = try container.decodeIfPresent(String.self, forKey: .failure)
            self = .failed(failure.flatMap(LinkFailure.init(rawValue:)) ?? .other)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let state: State =
            switch self {
            case .idle: .idle
            case .connecting: .connecting
            case .up: .up
            case .failed: .failed
            }
        try container.encode(state.rawValue, forKey: .state)
        if case .failed(let failure) = self { try container.encode(failure.rawValue, forKey: .failure) }
    }
}
