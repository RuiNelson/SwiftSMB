extension Int {
    /// Converts the integer to UInt32 or throws if it cannot be represented.
    func asUInt32(operation: SMBError.InvalidArgumentOperation) throws -> UInt32 {
        // `Int(UInt32.max)` would trap where `Int` is 32-bit.
        guard let value = UInt32(exactly: self) else {
            throw SMBError.invalidArgument(
                cause: .byteCountCannotBeRepresentedAsUInt32(self),
                onOperation: operation
            )
        }

        return value
    }
}
