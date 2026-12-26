/// The wire contract shared by a proxy call and its daemon export.
package struct BusOperation<Input: Sendable, Reply: Sendable>: Sendable {
    package let name: String
    package let mayWait: Bool
    package let input: BusBody<Input>
    package let reply: BusBody<Reply>

    /// Declares `name`, its bodies and whether the operation may wait on external work.
    init(_ name: String, _ input: BusBody<Input>, mayWait: Bool = false, reply: BusBody<Reply>) {
        self.name = name
        self.mayWait = mayWait
        self.input = input
        self.reply = reply
    }
}
