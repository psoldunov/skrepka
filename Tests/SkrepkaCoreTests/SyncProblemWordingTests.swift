import SkrepkaSync
import Testing

@testable import SkrepkaCore

@Suite("What stands between this device and the others")
struct SyncProblemWordingTests {
    @Test("a refused permission is its own problem, whichever half of discovery hit it")
    func permission() {
        let denied = DiscoveryError.localNetworkDenied
        #expect(DiagnosticsProblem(.discovery(denied)) == .localNetworkDenied)
        #expect(DiagnosticsProblem(.publishing(denied, willRetry: true)) == .localNetworkDenied)
    }

    @Test("a report carries the error's words, and a headline does not")
    func reason() {
        let problem = DiagnosticsProblem(
            .publishing(DiscoveryError.advertisingFailed(reason: "no avahi"), willRetry: true))
        #expect(problem.detail.contains("Reason: could not publish the service: no avahi."))
        #expect(problem.detail.hasSuffix("Skrepka tries again by itself."))
        #expect(!problem.summary.contains("avahi"))
    }

    @Test("what stops recording comes first, and the rest keep the order they were found in")
    func ranking() {
        #expect(
            DiagnosticsProblem.ranked([.clockNotSet, .notVisible, .clipboardNeedsShellExtension])
                == [.clipboardNeedsShellExtension, .clockNotSet, .notVisible])
    }
}
