import Foundation
import Logging

/// Which interfaces the announcer has a socket on, kept in step with the
/// machine's.
///
/// Read again every ``MDNSAnnouncer/interfacePollInterval`` rather than
/// followed through netlink: a poll is a `getifaddrs` call, and ten seconds is
/// well inside the time a user takes to open a peer list after joining Wi-Fi.
/// An interface that appears — or whose addresses change — gets a fresh socket
/// and is announced on (RFC 6762 §8.4: "if any of a host's IP addresses change,
/// it MUST re-announce those address records"); one that disappears is closed.
extension MDNSAnnouncer {
    /// Opens a socket on every current interface.
    ///
    /// A socket error is thrown only when **none** of the interfaces would open:
    /// that is the port being unshareable, which no later poll will fix. A
    /// single interface failing — a VPN tunnel without multicast, say — is
    /// logged and skipped. An error listing the interfaces is passed on.
    ///
    /// Throws `CancellationError` when a stop or restart overtook it, whether or
    /// not the last socket opened, so the start waiting on it goes no further.
    ///
    /// - Parameter run: The ``generation`` the sockets are for.
    func openSockets(for run: Int) async throws {
        let interfaces = try currentInterfaces()
        var lastError: (any Error)?
        for interface in interfaces {
            do {
                try await open(interface, for: run)
            } catch {
                guard run == generation else { throw CancellationError() }
                logger.notice(
                    "cannot answer mDNS on an interface",
                    metadata: ["interface": "\(interface.name)", "reason": "\(error)"])
                lastError = error
            }
        }
        if sockets.isEmpty, let lastError { throw lastError }
    }

    /// Polls the interfaces for as long as a run lasts.
    ///
    /// Each poll carries the run it is for: one that was already queued when a
    /// stop came in is past the sleep that cancelling ends.
    ///
    /// - Parameter run: The ``generation`` to poll for.
    func startInterfaceWatch(for run: Int) {
        interfaceWatch?.cancel()
        interfaceWatch = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: Self.interfacePollInterval)
                } catch {
                    return
                }
                await self?.refreshInterfaces(for: run)
            }
        }
    }

    /// Closes the sockets of interfaces that went away or changed, and opens
    /// one on each that is new.
    ///
    /// An interface that will not open is retried at the next poll, so it is
    /// logged as a notice rather than a warning.
    ///
    /// - Parameter run: The ``generation`` to do it for. Once that is over, no
    ///   further socket is opened or closed: those there now belong to another.
    func refreshInterfaces(for run: Int) async {
        guard run == generation else { return }
        let interfaces: [MDNSInterface]
        do {
            interfaces = try currentInterfaces()
        } catch {
            logger.notice("cannot list network interfaces", metadata: ["reason": "\(error)"])
            return
        }
        let wanted = Dictionary(uniqueKeysWithValues: interfaces.map { ($0.index, $0) })
        for (index, socket) in sockets where wanted[index] != socket.interface {
            guard run == generation else { return }
            await close(index)
        }
        for interface in interfaces where sockets[interface.index] == nil {
            do {
                try await open(interface, for: run)
                if phase == .established { joinLink(interface.index) }
            } catch {
                guard run == generation else { return }
                logger.notice(
                    "cannot answer mDNS on an interface",
                    metadata: ["interface": "\(interface.name)", "reason": "\(error)"])
            }
        }
    }

    /// Opens a socket on one interface and starts reading from it.
    ///
    /// Opening waits on the event loop and ignores cancellation, so a stop can
    /// come in between. It cannot see a socket that is still being opened, so
    /// the socket is closed here instead.
    ///
    /// Throws `CancellationError` when a stop or restart ended that run, which
    /// leaves nothing open.
    ///
    /// - Parameters:
    ///   - interface: The interface to answer on.
    ///   - run: The ``generation`` this socket is for.
    private func open(_ interface: MDNSInterface, for run: Int) async throws {
        guard run == generation else { throw CancellationError() }
        let socket = try await openSocket(interface)
        guard run == generation else {
            await socket.close()
            throw CancellationError()
        }
        sockets[interface.index] = socket
        readers[interface.index] = Task { [weak self] in
            for await packet in socket.packets {
                guard !Task.isCancelled else { return }
                await self?.receive(packet, on: interface.index)
            }
        }
        logger.info(
            "answering mDNS",
            metadata: ["interface": "\(interface.name)", "addresses": "\(interface.addresses)"])
    }

    private func close(_ index: Int) async {
        linkRounds[index]?.cancel()
        linkRounds[index] = nil
        readers[index]?.cancel()
        readers[index] = nil
        lastMulticast[index] = nil
        guard let socket = sockets.removeValue(forKey: index) else { return }
        await socket.close()
    }
}
