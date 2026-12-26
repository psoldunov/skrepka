import Foundation
import Logging
import SkrepkaCore
import SkrepkaIPC
import SkrepkaLinuxPlatform
import SkrepkaSync

/// The Linux daemon: the composition root.
///
/// ```
/// ClipboardBackend → ClipboardWatcher → CaptureIntake → SQLiteHistoryStore
///                                             ↓                  ↕
///                                         SyncSession  ↔  the paired devices
/// ```
///
/// Bring-up, tear-down and settings changes each span several awaits, so they
/// run one at a time through ``enqueue(_:)``.
public actor Daemon {
    /// How long the pairing window stays open when a client does not say.
    public static let defaultPairingWindow: Duration = .seconds(5 * 60)

    /// The longest pairing window a client can open. The bus takes the duration
    /// as a raw `u`, and one of `4294967295` would let strangers connect for a
    /// hundred and thirty years.
    public static let maximumPairingWindow: Duration = .seconds(30 * 60)

    /// How long diagnostics trust the GNOME Shell extension after a heartbeat.
    /// The extension reports every fifteen seconds, so two missed reports still
    /// leave room for a busy Shell main loop before coverage is declared stale.
    static let shellExtensionTimeout: Duration = .seconds(45)

    public let options: DaemonOptions
    let environment: [String: String]
    let logger: Logger
    let store: SQLiteHistoryStore
    let trust: FileTrustStore
    let displayName: String

    /// Changed only by ``performApplySettings(_:)``, on the lifecycle queue.
    let settingsFile: DaemonSettingsFile
    var settings: DaemonSettings

    // MARK: - Sync

    /// Lazy because its closures call back into this actor.
    private(set) lazy var session = makeSession()

    /// The session's file-size limit, kept in step with ``settings``.
    let fileSync: FileSyncPolicy
    let transfers = TransferMonitor()

    /// One system-bus connection for the whole process, shared by
    /// `AvahiDiscovery` and `ClockCheck`. It outlives sync being turned off.
    let systemBus = BusSession(bus: .system)

    /// The discovery ``session`` last opened, asked only who publishes this
    /// device. Nil when no responder answered.
    var discovery: AvahiDiscovery?

    /// Observes committed history writes independently of sync.
    var historyWatch: Task<Void, Never>?
    var historySignalTask: Task<Void, Never>?
    var historySignalPending = false

    // MARK: - Clipboard

    /// Every copy goes through here, watched or submitted.
    let intake = CaptureIntake()
    var clipboard: ClipboardBackend.Running?
    var watcher: ClipboardWatcher?
    /// Only a newer explicit pick advances this preparation generation.
    var latestPick = 0
    /// When the last written pick began, so a push waiting for bytes yields to it.
    var latestPickedAt: Date?
    /// The newest foreign submission's capture time, independent of delivery.
    var lastSubmittedCopyAt: Date?
    /// The last selection written, sharing its Data storage with the session.
    var lastSelectionWrite: (targets: [String: Data], purpose: SelectionWrite)?
    var captureTask: Task<Void, Never>?
    var sessionRestarts = 0
    var lastCapturedAt: Date?
    /// What capture probes: ``environment``, with the display filled in from
    /// the systemd user manager when this process started before the desktop
    /// exported one. See ``waitForDisplay(attempt:)``.
    var sessionEnvironment: [String: String]
    /// Where the user manager's environment is read from, or nil when
    /// ``environment`` names no session bus — which is every test's empty one.
    let userManager: UserManagerSource?
    /// The monotonic deadline through which the GNOME Shell extension's
    /// registration remains live. A deadline, rather than process-lifetime
    /// evidence of one submission, lets diagnostics recover when the extension
    /// is disabled, removed, or stops sending heartbeats.
    var shellExtensionDeadline: ContinuousClock.Instant?
    var sessionReport: SessionProbe.Report?

    // MARK: - Bookkeeping

    var lifecycleTail: Task<Void, Never>?
    var retentionSweepTask: Task<Void, Never>?
    var historyObservers: [UUID: AsyncStream<Void>.Continuation] = [:]
    var isStopping = false

    /// Creates the daemon and starts its history-change pump.
    /// - Parameter options: The daemon's storage, identity and sync configuration.
    /// - Parameter environment: The desktop session and configuration environment.
    /// - Parameter logger: The logger for daemon lifecycle and storage events.
    /// - Parameter userManager: where to ask for a display when `environment`
    ///   names none. Nil means the systemd user manager on the session bus
    ///   `environment` names — see ``waitForDisplay(attempt:)``.
    public init(
        options: DaemonOptions,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        logger: Logger = Logger(label: "skrepka.daemon"),
        userManager: UserManagerSource? = nil
    ) throws {
        self.options = options
        self.environment = environment
        sessionEnvironment = environment
        self.userManager = userManager ?? .sessionBus(in: environment)
        self.logger = logger
        displayName =
            options.displayName.isEmpty
            ? DeviceName.current(environment: environment) : options.displayName
        settingsFile = DaemonSettingsFile(url: options.settingsURL(environment: environment))
        settings = settingsFile.load(logger: logger)
        fileSync = FileSyncPolicy(maximumBytes: settings.fileSync.maximumBytes)
        store = try SQLiteHistoryStore(
            location: options.storeURL(environment: environment),
            retention: settings.retentionPolicy
        )
        trust = FileTrustStore(url: options.deviceKeyURL(environment: environment), peers: store)
        Task { [weak self] in await self?.watchHistory() }
    }
}
