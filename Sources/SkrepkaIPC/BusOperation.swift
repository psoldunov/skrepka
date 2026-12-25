/// The wire contract shared by a proxy call and its daemon export.
package struct BusOperation<Input: Sendable, Reply: Sendable>: Sendable {
    package let name: String
    package let input: BusBody<Input>
    package let reply: BusBody<Reply>
    package let checksArgumentCount: Bool

    /// Declares the request and reply bodies. Older operations can defer
    /// arity checks to their codecs to preserve what foreign callers receive.
    init(_ name: String, _ input: BusBody<Input>, reply: BusBody<Reply>, checksArgumentCount: Bool = true) {
        self.name = name
        self.input = input
        self.reply = reply
        self.checksArgumentCount = checksArgumentCount
    }
}
