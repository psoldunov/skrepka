/// The wire contract shared by a proxy call and its daemon export.
package struct BusOperation<Input: Sendable, Reply: Sendable>: Sendable {
    package let name: String
    package let input: BusBody<Input>
    package let reply: BusBody<Reply>

    /// Declares a named operation and its typed request and reply bodies.
    init(_ name: String, _ input: BusBody<Input>, reply: BusBody<Reply>) {
        self.name = name
        self.input = input
        self.reply = reply
    }
}
