extension Duration {
    /// Whole nanoseconds, for `DBusClient.Connection.send(_:timeoutNanoseconds:)`
    /// — which takes a `UInt64` rather than a `Duration`.
    ///
    /// Saturating rather than trapping at both ends: a negative deadline is a
    /// deadline that has passed, and one longer than 584 years is one nothing is
    /// waiting for. Neither is worth crashing a daemon over.
    package var wholeNanoseconds: UInt64 {
        let parts = components
        guard parts.seconds > 0 || parts.attoseconds > 0 else { return 0 }
        let seconds = UInt64(clamping: parts.seconds)
        let (scaled, overflowed) = seconds.multipliedReportingOverflow(by: 1_000_000_000)
        guard !overflowed else { return .max }
        let (total, wrapped) = scaled.addingReportingOverflow(
            UInt64(clamping: parts.attoseconds) / 1_000_000_000)
        return wrapped ? .max : total
    }
}
