/// The version printed by `skrepkad`, `skrepka` and diagnostics.
///
/// Bump this with `Info.plist`'s `CFBundleShortVersionString`.
/// `DaemonVersionTests.matchesTheBundleVersion` checks that they agree.
public enum DaemonVersion {
    public static let current = "0.5.1"
}
