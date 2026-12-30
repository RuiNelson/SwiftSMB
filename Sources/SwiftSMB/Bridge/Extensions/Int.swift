extension Int {
    /// Converts the integer to UInt32 or throws if it cannot be represented.
    func asUInt32(operation: String) throws -> UInt32 {
        // `Int(UInt32.max)` would trap where `Int` is 32-bit.
        guard let value = UInt32(exactly: self) else {
            throw SMBError.unknown(
                operation: operation,
                message: "Byte count \(self) cannot be represented as UInt32"
            )
        }

        return value
    }
}
