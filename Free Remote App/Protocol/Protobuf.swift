import Foundation

/// Minimal protobuf encoder covering the wire types the Android TV Remote protocol uses.
nonisolated struct ProtoWriter {
    private(set) var data = Data()

    mutating func varint(_ field: Int, _ value: Int) {
        appendVarint(UInt64(field << 3))
        appendVarint(UInt64(bitPattern: Int64(value)))
    }

    mutating func bytes(_ field: Int, _ value: Data) {
        appendVarint(UInt64(field << 3 | 2))
        appendVarint(UInt64(value.count))
        data.append(value)
    }

    mutating func string(_ field: Int, _ value: String) {
        bytes(field, Data(value.utf8))
    }

    /// Writes a nested message built by `build`.
    mutating func message(_ field: Int, _ build: (inout ProtoWriter) -> Void) {
        var inner = ProtoWriter()
        build(&inner)
        bytes(field, inner.data)
    }

    private mutating func appendVarint(_ value: UInt64) {
        data.append(Varint.encode(value))
    }
}

nonisolated struct ProtoField {
    let number: Int
    let varint: UInt64?
    let bytes: Data?
}

nonisolated enum ProtoReader {
    /// Parses the top-level fields of a message. Unknown wire types stop parsing.
    static func parse(_ data: Data) -> [ProtoField] {
        var fields: [ProtoField] = []
        var offset = 0
        let bytes = [UInt8](data)
        while offset < bytes.count {
            guard let (tag, tagSize) = Varint.decode(bytes, at: offset) else { break }
            offset += tagSize
            let number = Int(tag >> 3)
            switch tag & 7 {
            case 0:
                guard let (value, size) = Varint.decode(bytes, at: offset) else { return fields }
                offset += size
                fields.append(ProtoField(number: number, varint: value, bytes: nil))
            case 2:
                guard let (length, size) = Varint.decode(bytes, at: offset) else { return fields }
                offset += size
                let end = offset + Int(length)
                guard end <= bytes.count else { return fields }
                fields.append(ProtoField(number: number, varint: nil, bytes: Data(bytes[offset..<end])))
                offset = end
            case 1:
                offset += 8
            case 5:
                offset += 4
            default:
                return fields
            }
        }
        return fields
    }
}

nonisolated extension Array where Element == ProtoField {
    func first(_ number: Int) -> ProtoField? { first { $0.number == number } }
}

nonisolated enum Varint {
    static func encode(_ value: UInt64) -> Data {
        var value = value
        var out = Data()
        while value >= 0x80 {
            out.append(UInt8(value & 0x7F) | 0x80)
            value >>= 7
        }
        out.append(UInt8(value))
        return out
    }

    /// Returns the decoded value and the number of bytes consumed, or nil if incomplete.
    static func decode(_ bytes: [UInt8], at start: Int = 0) -> (UInt64, Int)? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        var index = start
        while index < bytes.count, shift < 64 {
            let byte = bytes[index]
            result |= UInt64(byte & 0x7F) << shift
            index += 1
            if byte & 0x80 == 0 { return (result, index - start) }
            shift += 7
        }
        return nil
    }
}
