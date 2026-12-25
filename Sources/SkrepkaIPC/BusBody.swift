import DBUS

/// A typed D-Bus body and the argument metadata used to introspect it.
package struct BusBody<Value: Sendable>: Sendable {
    package let fields: [DBusObjectServer.MethodArg]
    package let encode: @Sendable (Value) throws -> [DBusValue]
    package let decode: @Sendable (ArraySlice<DBusValue>) throws -> Value?

    /// Pairs two bodies in wire order, keeping the fields and codecs together.
    func followed<Next>(by next: BusBody<Next>) -> BusBody<(Value, Next)> {
        BusBody<(Value, Next)>(
            fields: fields + next.fields,
            encode: { try encode($0.0) + next.encode($0.1) },
            decode: {
                guard let first = try decode($0.prefix(fields.count)),
                    let second = try next.decode($0.dropFirst(fields.count))
                else { return nil }
                return (first, second)
            }
        )
    }

    /// Declares one named wire field with a codec for its Swift value.
    static func field(
        _ name: String,
        type: String,
        encode: @escaping @Sendable (Value) throws -> DBusValue,
        decode: @escaping @Sendable (DBusValue?) throws -> Value?
    ) -> Self {
        Self(
            fields: [.init(name: name, type: type)],
            encode: { [try encode($0)] },
            decode: { try decode($0.first) }
        )
    }

    /// Carries a versioned document in one string. Settings patches hide JSON
    /// decoder details from foreign callers, as the legacy service did.
    static func json(_ name: String, _ type: Value.Type, hidingDecodeErrors: Bool = false) -> Self
    where Value: SkrepkaDocument {
        field(
            name,
            type: "s",
            encode: { .string(try SkrepkaDocumentCoding.encode($0)) },
            decode: {
                guard case .string(let json) = $0 else { return nil }
                if hidingDecodeErrors { return try? SkrepkaDocumentCoding.decode(type, from: json) }
                return try SkrepkaDocumentCoding.decode(type, from: json)
            }
        )
    }
}

extension BusBody where Value == Void {
    /// A body with no fields.
    static var empty: Self {
        Self(fields: [], encode: { _ in [] }, decode: { _ in () })
    }
}

extension BusBody where Value == String {
    /// Carries an unstructured string in a named field.
    static func text(_ name: String) -> Self {
        field(
            name,
            type: "s",
            encode: { .string($0) },
            decode: {
                guard case .string(let value) = $0 else { return nil }
                return value
            }
        )
    }
}

extension BusBody where Value == ClipSelector {
    /// Carries a clip position or hash in its CLI spelling.
    static var selector: Self {
        field(
            "selector",
            type: "s",
            encode: { .string($0.wireValue) },
            decode: {
                guard case .string(let value) = $0 else { return nil }
                return ClipSelector(value)
            }
        )
    }
}

extension BusBody where Value == CopyStyle {
    /// Carries a copy style and rejects unknown spellings.
    static var copyStyle: Self {
        field(
            "style",
            type: "s",
            encode: { .string($0.wireValue) },
            decode: {
                guard case .string(let value) = $0 else { return nil }
                return CopyStyle(wireValue: value)
            }
        )
    }
}

extension BusBody where Value == UInt32 {
    /// Carries an unsigned integer. Some legacy requests accept narrower
    /// integers, and History and OpenPairing default unreadable input to zero.
    static func number(_ name: String, tolerant: Bool = false, fallback: UInt32? = nil) -> Self {
        field(
            name,
            type: "u",
            encode: { .uint32($0) },
            decode: {
                switch $0 {
                case .uint32(let value): value
                case .int32(let value) where tolerant && value >= 0: UInt32(value)
                case .uint16(let value) where tolerant: UInt32(value)
                default: fallback
                }
            }
        )
    }
}

extension BusBody where Value == Bool {
    /// Carries a Boolean in a named field.
    static func flag(_ name: String) -> Self {
        field(
            name,
            type: "b",
            encode: { .boolean($0) },
            decode: {
                guard case .boolean(let value) = $0 else { return nil }
                return value
            }
        )
    }
}
