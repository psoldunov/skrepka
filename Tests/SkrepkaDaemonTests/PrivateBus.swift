import Foundation
import Glibc
import Testing

/// A `dbus-daemon` of a test's own, on a socket no desktop session shares.
///
/// It runs from a config written here rather than from `--session`, whose
/// system config names no `<listen>` address on NixOS.
struct PrivateBus {
    let process: Process
    /// Where to connect, as a D-Bus address.
    let address: String

    /// Creates the folder and starts a private bus in it.
    ///
    /// A bus that prints no usable address is stopped here, because the caller's
    /// `defer` is not yet in place.
    ///
    /// - Parameter directory: The folder to create, readable by this user alone.
    /// - Returns: The running bus, for ``stop()``.
    /// - Throws: When the folder or the process cannot be set up, or the bus
    ///   prints no unix address.
    static func start(in directory: URL) throws -> PrivateBus {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        let process = try makeProcess(in: directory)
        try process.run()
        do {
            let pipe = try #require(process.standardOutput as? Pipe)
            let address = try #require(String(data: pipe.fileHandleForReading.availableData, encoding: .utf8))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            try #require(address.hasPrefix("unix:"))
            return PrivateBus(process: process, address: address)
        } catch {
            PrivateBus(process: process, address: "").stop()
            throw error
        }
    }

    /// Configures a bus with its own socket and no service activation.
    ///
    /// - Parameter directory: The folder its config and socket go in.
    /// - Returns: The process, not started.
    /// - Throws: When the config cannot be written.
    private static func makeProcess(in directory: URL) throws -> Process {
        let config = directory.appending(path: "bus.conf")
        try """
        <busconfig>
          <listen>unix:path=\(directory.path)/bus</listen>
          <auth>EXTERNAL</auth>
          <policy context="default">
            <allow own="*"/>
            <allow send_destination="*" eavesdrop="false"/>
            <allow receive_sender="*"/>
          </policy>
        </busconfig>
        """.write(to: config, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/env")
        process.arguments = ["dbus-daemon", "--config-file=\(config.path)", "--nofork", "--print-address"]
        process.standardOutput = Pipe()
        return process
    }

    /// Reaps the subprocess even when the runner passes down a blocked SIGTERM.
    func stop() {
        if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
    }
}
