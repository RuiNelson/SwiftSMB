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
            // Clamping keeps a value that does not fit a 32-bit `Int` from trapping; no reply is that long, so using it
            // fails.
            try Int(clamping: integer(at: offset, as: UInt32.self))
        }

        /// The UTF-16 string at `offset`, `byteCount` bytes long.
        func string(at offset: Int, byteCount: Int) throws -> String {
            let bytes = try bytes(at: offset, count: byteCount)
            let codeUnits = (0 ..< byteCount / 2).lazy.map { index in
                UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: index * 2, as: UInt16.self))
            }
            return String(decoding: codeUnits, as: UTF16.self)
        }

        /// The path at `offset`, `byteCount` bytes long, with `/` between its components.
        func path(at offset: Int, byteCount: Int) throws -> String {
            try string(at: offset, byteCount: byteCount).replacingOccurrences(of: "\\", with: "/")
        }
    }
}

extension Data {
    /// Appends the bytes of `value`, least significant first, as SMB sends integers.
    mutating func appendLittleEndian(_ value: some FixedWidthInteger) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
