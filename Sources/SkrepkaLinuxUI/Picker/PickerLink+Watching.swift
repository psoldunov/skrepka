import Foundation
import SkrepkaIPC

extension PickerLink {
    /// Reports what is arriving now, then every change, reconnecting as
    /// ``watchHistory(retryAfter:)`` does.
    ///
    /// Straight to `report` rather than through the queue: a snapshot is the
    /// whole state and asks the daemon nothing, so there is no call to keep in
    /// order, and a bar that waited behind a search reply would lag the bytes.
    /// Subscribed before the first read, so a change between the two is not
    /// lost. A daemon older than version 5 has neither member; each failure
    /// here is that, or the daemon going away, and both end in the same retry.
    /// - Parameter retry: Delay before reconnecting after the stream ends or fails.
    ///
    /// Connection loss clears the displayed fractions. Only cancellation interrupts
    /// the retry delay, and the loop condition ends the cancelled watcher.
    func watchTransfers(retryAfter retry: Duration) async {
        while !Task.isCancelled {
            if let daemon = try? await connect(), let changes = try? await daemon.transferChanges() {
                if let now = try? await daemon.transfers() { report(.transfers(Self.fractions(now))) }
                for await snapshot in changes { report(.transfers(Self.fractions(snapshot))) }
                report(.transfers([:]))
            }
            try? await Task.sleep(for: retry)
        }
    }

    /// Indexes the latest transfer fractions by clip hash.
    /// - Parameter document: The daemon's transfer snapshot.
    /// - Returns: One fraction per hash, keeping the last duplicate.
    static func fractions(_ document: TransfersDocument) -> [String: Double] {
        Dictionary(document.transfers.map { ($0.contentHash, $0.fraction) }) { _, last in last }
    }
}
