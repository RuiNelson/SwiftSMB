import Foundation

extension Bridge {
    /// Reads the fields of a reply as the server sent it: little-endian integers and UTF-16 names, at fixed offsets.
    ///
    /// Everything in a reply comes from the server, lengths and offsets included, so every read is checked against the
    /// end of the buffer and throws ``SMBStatus/invalidNetworkResponse`` instead of going past it.
    struct ReplyReader {
        let buffer: UnsafeRawBufferPointer
        /// The operation reported in a thrown error.
        let operation: String
        /// Whether the server had more to say than the length it was given.
        let isPartial: Bool

        init(_ buffer: UnsafeRawBufferPointer, operation: String, isPartial: Bool = false) {
            self.buffer = buffer
            self.operation = operation
            self.isPartial = isPartial
        }

        var count: Int {
            buffer.count
        }

        /// The error of a reply that does not hold together.
        func malformed(_ message: String) -> SMBError {
            .ntStatus(.invalidNetworkResponse, posixCode: nil, operation: operation, message: message)
        }

        /// The bytes from `offset` on, `count` of them.
        func bytes(at offset: Int, count: Int) throws -> UnsafeRawBufferPointer {
            guard offset >= 0, count >= 0, offset <= buffer.count, count <= buffer.count - offset else {
                throw malformed("Server returned an incomplete reply")
            }
            return UnsafeRawBufferPointer(rebasing: buffer[offset ..< offset + count])
        }

        /// The integer at `offset`.
        func integer<Integer: FixedWidthInteger>(at offset: Int, as _: Integer.Type = Integer.self) throws -> Integer {
            let bytes = try bytes(at: offset, count: MemoryLayout<Integer>.size)
            return Integer(littleEndian: bytes.loadUnaligned(as: Integer.self))
        }

        /// The 32-bit integer at `offset`, as a length or an offset into the reply.
        func length(at offset: Int) throws -> Int {
            // No reply is as long as the limit, so using a value past it fails anyway. The limit leaves room to add
            // other offsets to it where `Int` has 32 bits.
            try Int(min(integer(at: offset, as: UInt32.self), 1 << 30))
        }

        /// Runs `body` with the offset of each entry of a chain, whose entries start with how far away the next one is,
        /// or zero in the last one. An empty reply has none.
        ///
        /// - Parameter minimumLength: The least an entry takes. Entries that overlapped would make a short reply say as
        /// much as a long one.
        func forEachEntry(minimumLength: Int, _ body: (_ offset: Int) throws -> Void) throws {
            var offset = 0
            while offset < count {
                try body(offset)
                let distance = try length(at: offset)
                guard distance > 0 else { return }
                guard distance >= minimumLength, distance < count - offset else {
                    throw malformed("Server returned entries that overlap or end before their reply does")
                }
                offset += distance
            }
        }

        /// The UTF-16 string at `offset`, `byteCount` bytes long.
        func string(at offset: Int, byteCount: Int) throws -> String {
            try String(decoding: codeUnits(at: offset, byteCount: byteCount), as: UTF16.self)
        }

        /// The UTF-16 code units at `offset`, `byteCount` bytes long.
        private func codeUnits(at offset: Int, byteCount: Int) throws -> [UInt16] {
            let bytes = try bytes(at: offset, count: byteCount)
            return (0 ..< byteCount / 2).map { index in
                UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: index * 2, as: UInt16.self))
            }
        }

        /// The path at `offset`, `byteCount` bytes long, with `/` between its components.
        func path(at offset: Int, byteCount: Int) throws -> String {
            // Code unit by code unit: a separator before a combining mark is part of one `Character` with it.
            let codeUnits = try codeUnits(at: offset, byteCount: byteCount).map { codeUnit in
                codeUnit == UInt16(UInt8(ascii: "\\")) ? UInt16(UInt8(ascii: "/")) : codeUnit
            }
            return String(decoding: codeUnits, as: UTF16.self)
        }
    }
}

extension Data {
    /// Appends the bytes of `value`, least significant first, as SMB sends integers.
    mutating func appendLittleEndian(_ value: some FixedWidthInteger) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
