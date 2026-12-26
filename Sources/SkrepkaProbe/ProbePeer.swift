import Foundation
import SkrepkaSync

/// A headless Skrepka peer: it speaks the whole protocol and **never touches a
/// pasteboard**.
///
/// That is the point of it. Two Mac desktop sessions would put Universal
/// Clipboard back in the test loop, which is the collision design §3 exists to
/// keep out, so the stand-in peer has no clipboard at all and advertises
/// `plat=linux` by default. A live push that arrives here is printed.
///
/// It depends on `SkrepkaSync` and not on `SkrepkaCore`, so it builds on Linux.
public actor ProbePeer {
    /// How long `--pair` accepts new devices. A pairing closes it sooner.
    private static let pairingWindow: Duration = .seconds(24 * 60 * 60)

    let options: ProbeOptions
    let store: ProbeStore
    let addresses = TypedAddresses()
    let session: SyncSession

    /// Prints each incoming pairing as it arrives.
    private var approvals: Task<Void, Never>?
    /// The incoming pairing printed last, which is the one the operator means.
    var printed: SyncProposal.ID?

    /// The store, for the command loop that shares it.
    public nonisolated var historyStore: ProbeStore { store }

    /// Builds a headless peer without opening a network listener.
    /// - Parameter options: The identity, history, network and pairing choices.
    /// - Throws: The history store's initialization error.
    public init(options: ProbeOptions) throws {
        self.options = options
        store = try ProbeStore(url: options.storeURL)
        var policy = SyncPolicy.mac
        policy.platform = options.platform
        policy.ports = ListenerPorts(sync: options.port, mayFallBack: false)
        policy.ports.pairing = 0
        session = SyncSession(
            name: options.name,
            policy: policy,
            trust: ProbeTrustStore(url: options.identityURL, peers: store),
            history: store,
            fileSync: FileSyncPolicy(),
            transfers: TransferMonitor(),
            discovery: { [addresses] in addresses },
            clipboard: { meta, payloads, _ in
                ProbeOutput.say(
                    """
                    live push  \(meta.contentHash.prefix(12))  \
                    \(payloads.count) representation(s)  \(ProbeFormat.oneLine(meta.preview))
                    """
                )
                return nil
            },
            log: { ProbeOutput.say($0) }
        )
    }

    // MARK: - Lifecycle

    public func start() async throws {
        try await session.setEnabled(true)
        if options.opensPairingListener {
            _ = try await session.openPairing(for: Self.pairingWindow)
        }
        approvals = Task { [weak self, session] in
            var seen: Set<SyncProposal.ID> = []
            for await state in await session.states() {
                for proposal in state.proposals
                where proposal.direction == .incoming && seen.insert(proposal.id).inserted {
                    await self?.present(proposal)
                }
            }
        }
        ProbeOutput.say(await statusLines().joined(separator: "\n"))
    }

    public func stop() async {
        approvals?.cancel()
        // Turning off reports nothing by throwing; only turning on does.
        try? await session.setEnabled(false)
    }

    /// Prints an incoming pairing, and accepts it unless the operator asked to
    /// be asked.
    ///
    /// The code is printed either way, because the operator comparing it with
    /// the other machine's screen is the whole of the defence. Accepting by
    /// itself is right for a scripted run and wrong for a security claim.
    private func present(_ proposal: SyncProposal) async {
        printed = proposal.id
        ProbeOutput.say(
            """

            ── pairing request ──────────────────────────────
              device  \(proposal.name) (\(proposal.deviceID.fingerprint))
              code    \(proposal.code)
            \(options.confirmsPairing
                ? "  compare it with the other screen, then: accept | reject"
                : "  accepted automatically (start with --confirm-pairing to be asked)")
            ─────────────────────────────────────────────────
            """
        )
        guard !options.confirmsPairing else { return }
        do {
            try await session.answer(proposal.id, accept: true)
        } catch {
            ProbeOutput.fail("could not pair: \(error)")
        }
    }

    // MARK: - What it is

    public func statusLines() async -> [String] {
        let state = await session.state
        guard let deviceID = state.deviceID else { return ["not running"] }
        let paired = state.peers.count { $0.paired != nil }
        return [
            "device   \(deviceID.hex)",
            "code     \(deviceID.fingerprint)",
            "name     \(options.name)  platform \(options.platform.rawValue)",
            "sync     port \(state.syncPort ?? 0)",
            state.window.map { "pairing  port \($0.port) — accepting new devices" }
                ?? "pairing  closed — start with --pair to accept new devices",
            "store    \(options.storeURL.path)",
            paired == 0 ? "peers    none" : "peers    \(paired) paired",
        ]
    }
}

/// Everything the probe prints.
///
/// One place, so a run can be redirected and read later, and so nothing here
/// reaches for a logger that does not exist on both platforms.
public enum ProbeOutput {
    /// Written through `FileHandle` rather than `print`, and that is a
    /// portability requirement rather than a preference: flushing `print`'s
    /// buffer means touching `stdout`, which on Glibc is a mutable global and is
    /// therefore not concurrency-safe under Swift 6. `FileHandle` writes
    /// straight through, so an operator watching a redirected log sees each line
    /// as it happens without anything having to be flushed.
    public static func say(_ message: String) {
        FileHandle.standardOutput.write(Data((message + "\n").utf8))
    }

    public static func fail(_ message: String) {
        FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    }
}

/// Shared formatting, so two commands do not render the same value two ways.
enum ProbeFormat {
    /// A preview on one line, clipped, so a list stays a list.
    static func oneLine(_ text: String, limit: Int = 60) -> String {
        let flattened = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        guard flattened.count > limit else { return flattened }
        return flattened.prefix(limit) + "…"
    }
}
