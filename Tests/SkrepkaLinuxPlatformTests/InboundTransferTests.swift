import CWaylandClient
import Foundation
import Glibc
import Testing

@testable import SkrepkaLinuxPlatform

/// Every way one representation's pipe can end, and which of them leaves bytes
/// worth recording.
@Suite("Inbound clipboard transfer")
struct InboundTransferTests {
    private static let sent = Data("copied".utf8)
    /// How long a pipe may take to report its other end closed, in milliseconds.
    private static let patience: Int32 = 5000

    @Test("a closed pipe completes the transfer with everything that was written")
    func completesAtEndOfFile() throws {
        let pipe = try Self.makePipe()
        let transfer = InboundTransfer(target: "text/plain", fileDescriptor: pipe.reader)
        Self.write(Self.sent, to: pipe.writer)
        close(pipe.writer)

        Self.drain(transfer)

        #expect(transfer.isFinished)
        #expect(transfer.isComplete)
        #expect(transfer.bytes == Self.sent)
    }

    @Test("an open pipe with nothing left to read is still in progress")
    func waitsForTheWriter() throws {
        let pipe = try Self.makePipe()
        let transfer = InboundTransfer(target: "text/plain", fileDescriptor: pipe.reader)
        Self.write(Self.sent, to: pipe.writer)

        transfer.readAvailable()
        transfer.expireIfOverdue()
        #expect(!transfer.isFinished)
        #expect(!transfer.isComplete)

        close(pipe.writer)
        Self.drain(transfer)
        #expect(transfer.isComplete)
        #expect(transfer.bytes == Self.sent)
    }

    @Test(
        "a payload over the ceiling is dropped, one at it is kept",
        arguments: [(0, true), (1, false)])
    func enforcesTheCeiling(excess: Int, isKept: Bool) throws {
        let size = LinuxClipboardLimits.maximumRepresentationBytes + excess
        let transfer = InboundTransfer(target: "image/png", fileDescriptor: try Self.makeFile(of: size))

        transfer.readAvailable()

        #expect(transfer.isFinished)
        #expect(transfer.isComplete == isKept)
        #expect(transfer.bytes.count == (isKept ? size : 0))
    }

    @Test("a transfer past its deadline ends without its partial bytes")
    func expires() throws {
        let pipe = try Self.makePipe()
        defer { close(pipe.writer) }
        let started = ContinuousClock.now.advanced(by: .zero - LinuxClipboardLimits.transferTimeout)
        let transfer = InboundTransfer(target: "text/plain", fileDescriptor: pipe.reader, now: started)
        Self.write(Self.sent, to: pipe.writer)
        transfer.readAvailable()

        transfer.expireIfOverdue()

        #expect(transfer.isFinished)
        #expect(!transfer.isComplete)
        #expect(transfer.bytes.isEmpty)
        #expect(Self.hasNoReader(pipe.writer))
    }

    @Test("a descriptor that cannot be read ends the transfer incomplete")
    func failsOnReadError() {
        let transfer = InboundTransfer(
            target: "text/plain", fileDescriptor: open("/dev/null", O_WRONLY | O_CLOEXEC))

        transfer.readAvailable()

        #expect(transfer.isFinished)
        #expect(!transfer.isComplete)
    }

    @Test("a cancelled transfer releases its descriptor and stays incomplete")
    func cancels() throws {
        let pipe = try Self.makePipe()
        defer { close(pipe.writer) }
        let transfer = InboundTransfer(target: "text/plain", fileDescriptor: pipe.reader)

        transfer.cancel()
        transfer.readAvailable()

        #expect(transfer.isFinished)
        #expect(!transfer.isComplete)
        #expect(Self.hasNoReader(pipe.writer))
    }

    /// A pipe whose read end does not block, as the capture opens it.
    ///
    /// - Returns: Both ends. The transfer closes the reader, the test the writer.
    private static func makePipe() throws -> (reader: Int32, writer: Int32) {
        var ends: [Int32] = [-1, -1]
        try #require(pipe2(&ends, O_CLOEXEC | O_NONBLOCK) == 0)
        return (ends[0], ends[1])
    }

    /// Reads whenever the descriptor has something to say, as the event loop does.
    ///
    /// Not one read: a child another test is spawning holds a copy of the write
    /// end until it execs, so the end of the file can arrive a moment late.
    private static func drain(_ transfer: InboundTransfer) {
        var entry = pollfd(fd: transfer.fileDescriptor, events: Int16(POLLIN), revents: 0)
        while !transfer.isFinished, poll(&entry, 1, patience) == 1 { transfer.readAvailable() }
    }

    /// Writes `data` to a pipe that has room for it.
    private static func write(_ data: Data, to descriptor: Int32) {
        let written = data.withUnsafeBytes { Glibc.write(descriptor, $0.baseAddress, $0.count) }
        #expect(written == data.count)
    }

    /// An unlinked sparse file, which reads like a pipe that delivered `size`
    /// bytes and closed.
    ///
    /// - Returns: Its descriptor, for the transfer to close.
    private static func makeFile(of size: Int) throws -> Int32 {
        let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).path
        let descriptor = open(path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        try #require(descriptor >= 0)
        unlink(path)
        try #require(ftruncate(descriptor, size) == 0)
        return descriptor
    }

    /// Whether the read end behind `writer` has been closed.
    private static func hasNoReader(_ writer: Int32) -> Bool {
        var entry = pollfd(fd: writer, events: 0, revents: 0)
        return poll(&entry, 1, patience) == 1 && entry.revents & Int16(POLLERR) != 0
    }
}
