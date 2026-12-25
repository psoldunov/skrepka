import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon

@Suite("Concurrent bus calls")
struct CallDispatchTests {
    @Test("a waiting call does not hold up the next client", .timeLimit(.minutes(1)))
    func waitingCallDoesNotBlock() async {
        let (entered, entry) = AsyncStream<Void>.makeStream()
        let (release, resume) = AsyncStream<Void>.makeStream()
        let dispatch = CallDispatch<Int>()
        let delivered = CallGateTests.Delivered()
        let (finished, completion) = AsyncStream<Void>.makeStream()
        await dispatch.receive(1, orderedAs: nil) { _ in
            entry.finish()
            for await _ in release {}
        }
        for await _ in entered {}
        await dispatch.receive(2, orderedAs: "client") {
            await delivered.append($0)
            completion.finish()
        }
        for await _ in finished {}
        #expect(await delivered.calls == [2])
        resume.finish()
        await dispatch.stop()
    }

    @Test("quick calls from one client keep their order", .timeLimit(.minutes(1)))
    func quickCallsStayOrdered() async {
        let (entered, entry) = AsyncStream<Void>.makeStream()
        let (release, resume) = AsyncStream<Void>.makeStream()
        let dispatch = CallDispatch<Int>()
        let delivered = CallGateTests.Delivered()
        let (finished, completion) = AsyncStream<Void>.makeStream()
        await dispatch.receive(1, orderedAs: "client") { value in
            entry.finish()
            for await _ in release {}
            await delivered.append(value)
        }
        for await _ in entered {}
        await dispatch.receive(2, orderedAs: "client") {
            await delivered.append($0)
            completion.finish()
        }
        #expect(await delivered.calls.isEmpty)
        resume.finish()
        for await _ in finished {}
        #expect(await delivered.calls == [1, 2])
        await dispatch.stop()
    }
}
