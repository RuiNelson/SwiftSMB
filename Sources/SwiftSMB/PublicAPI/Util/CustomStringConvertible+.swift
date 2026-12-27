extension CustomStringConvertible {
    /// Formats an unsigned integer as a hexadecimal string with a `0x` prefix.
    ///
    /// Used for the raw values of statuses, for example `0xC0000034`.
    func hex(_ value: some UnsignedInteger, uppercase: Bool = true) -> String {
        "0x\(String(value, radix: 16, uppercase: uppercase))"
    }
}
