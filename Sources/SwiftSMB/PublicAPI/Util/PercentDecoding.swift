/// Decoding of the percent escapes in URLs and in the string form of ``SMBLocation``.
extension StringProtocol {
    /// The string with every `%XX` escape decoded; a `%` not followed by two hexadecimal digits stays as it is. `nil`
    /// when the escapes don't give valid UTF-8.
    ///
    /// Foundation's `removingPercentEncoding` instead gives up on the whole string at the first such `%`.
    var percentDecoded: String? {
        let bytes = Array(utf8)
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: "%"), index + 2 < bytes.count,
               let high = Self.hexValue(bytes[index + 1]), let low = Self.hexValue(bytes[index + 2]) {
                output.append(high << 4 | low)
                index += 3
            }
            else {
                output.append(bytes[index])
                index += 1
            }
        }
        // Decoding replaces invalid bytes, so the result only has the same bytes when all of them were valid.
        let decoded = String(decoding: output, as: UTF8.self)
        return decoded.utf8.elementsEqual(output) ? decoded : nil
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0") ... UInt8(ascii: "9"): byte - UInt8(ascii: "0")
        case UInt8(ascii: "a") ... UInt8(ascii: "f"): byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A") ... UInt8(ascii: "F"): byte - UInt8(ascii: "A") + 10
        default: nil
        }
    }
}
