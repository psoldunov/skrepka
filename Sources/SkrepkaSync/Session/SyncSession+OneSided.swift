/// Warning about a device that may list this one without being listed back.
extension SyncSession {
    /// Keeps a warning about an outgoing pairing that ended without this
    /// device's user deciding so, if the other device may have saved it.
    ///
    /// One the other user had not accepted yet is judged once its connection
    /// has ended, which can be after this returns.
    func noteOneSided(_ entry: PairingDesk.Entry) {
        guard case .outgoing(_, let call) = entry.side, let name = entry.shown?.name else { return }
        guard entry.record == nil else { return warnOneSided(entry.deviceID, name: name) }
        Task {
            guard PairingDial.mayBeRecorded(after: await call.result) else { return }
            warnOneSided(entry.deviceID, name: name)
            announce()
        }
    }

    private func warnOneSided(_ deviceID: SyncDeviceID, name: String) {
        if paired[deviceID] == nil { oneSided[deviceID] = name }
    }
}
