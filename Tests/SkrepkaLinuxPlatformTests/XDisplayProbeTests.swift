import CX11
import Foundation
import Glibc
import Testing

@testable import SkrepkaLinuxPlatform

@Suite("X11 display probe")
struct XDisplayProbeTests {
    /// In a process of its own, because Xlib's I/O handler belongs to the
    /// process and another test here may already have replaced the default one,
    /// which exits.
    @Test("a server lost during the probe is an unusable display, not the end of the process")
    func survivesServerLoss() async {
        await #expect(processExitsWith: .success) {
            let server = try VanishingXServer()
            Thread.detachNewThread { server.serveUntilXFixes() }
            try #require(!XDisplayProbe.canConnect(server.displayName))
        }
    }

    /// The first display is lost while open and the second never opens. In a
    /// process of its own, so the handler replaced here is no other test's.
    @Test("the I/O handler the process had is back once a probe ends")
    func restoresIOErrorHandler() async {
        await #expect(processExitsWith: .success) {
            let server = try VanishingXServer()
            Thread.detachNewThread { server.serveUntilXFixes() }
            for displayName in [server.displayName, ":65432"] {
                _ = XSetIOErrorHandler { _ in 42 }
                try #require(!XDisplayProbe.canConnect(displayName))
                try #require(XSetIOErrorHandler(nil)?(nil) == 42)
            }
        }
    }
}

/// An X server with one screen and no extensions, which hangs up when a client
/// asks for XFIXES.
private struct VanishingXServer {
    /// X11 reaches display `n` over TCP on this port plus `n`.
    private static let basePort = 6000
    private static let requestHeaderBytes = 4

    /// The core requests an opening client waits for an answer to.
    private enum Opcode {
        static let getProperty: UInt8 = 20
        static let getInputFocus: UInt8 = 43
        static let queryExtension: UInt8 = 98
    }

    private let listener: Int32
    /// What to open to reach this server.
    let displayName: String

    /// Listens on a free loopback port.
    init() throws {
        listener = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let descriptor = listener
        let isListening = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, length) == 0 && listen(descriptor, 1) == 0
                    && getsockname(descriptor, $0, &length) == 0
            }
        }
        try #require(isListening)
        displayName = "127.0.0.1:\(Int(UInt16(bigEndian: address.sin_port)) - Self.basePort)"
    }

    /// Accepts one client and answers it until it asks for XFIXES.
    func serveUntilXFixes() {
        let client = accept(listener, nil, nil)
        defer { close(client) }
        guard let hello = Self.read(12, from: client) else { return }
        let authorization = [6, 8].map { Self.padded(Int(hello[$0]) | Int(hello[$0 + 1]) << 8) }.reduce(0, +)
        guard Self.read(authorization, from: client) != nil else { return }
        Self.write(Self.setup, to: client)

        var sequence: UInt16 = 0
        while let header = Self.read(Self.requestHeaderBytes, from: client) {
            sequence &+= 1
            let length = (Int(header[2]) | Int(header[3]) << 8) * 4 - Self.requestHeaderBytes
            guard let body = Self.read(length, from: client) else { return }
            switch header[0] {
            case Opcode.queryExtension where body.dropFirst(4).starts(with: Array("XFIXES".utf8)):
                return
            case Opcode.queryExtension, Opcode.getProperty, Opcode.getInputFocus:
                let reply = [1, 0, UInt8(sequence & 0xFF), UInt8(sequence >> 8)]
                Self.write(reply + [UInt8](repeating: 0, count: 28), to: client)
            default:
                continue
            }
        }
    }

    /// The connection setup reply: X11.0, one 32-bit pixmap format and one
    /// screen with one TrueColor visual.
    private static var setup: [UInt8] {
        let words: [UInt32] = [
            0, 0x0020_0000, 0x001F_FFFF, 0, 0xFFFF_0000, 0x0000_0101, 0xFF08_2020, 0,
            0x0020_2018, 0,
            1, 2, 0xFFFFFF, 0, 0, 0x0300_0400, 0x00C8_0100, 0x0001_0001, 3, 0x0118_0000,
            0x0001_0018, 0,
            3, 0x0100_0804, 0xFF0000, 0x00FF00, 0x0000FF, 0,
        ]
        let head: [UInt32] = [0x000B_0001, UInt32(words.count) << 16]
        return (head + words).flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) } }
    }

    /// `count` rounded up to X11's four-byte unit.
    private static func padded(_ count: Int) -> Int { (count + 3) / 4 * 4 }

    /// Exactly `count` bytes from the client, or nil once it has gone.
    private static func read(_ count: Int, from client: Int32) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: count)
        guard count > 0 else { return bytes }
        return recv(client, &bytes, count, Int32(MSG_WAITALL)) == count ? bytes : nil
    }

    /// Sends `bytes`, ignoring a client that has already gone.
    private static func write(_ bytes: [UInt8], to client: Int32) {
        _ = send(client, bytes, bytes.count, Int32(MSG_NOSIGNAL))
    }
}
