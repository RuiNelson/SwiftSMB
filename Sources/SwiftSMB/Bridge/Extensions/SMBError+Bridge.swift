#if canImport(Android)
    import Android
#endif
import Foundation
import SMB2

extension SMBError {
    static func fromBridge(_ context: Bridge.Context, operation: String, status: Int32? = nil) -> SMBError {
        let message = smb2_get_error(context.raw).map(String.init(cString:)) ?? ""
        let ntStatusCode = smb2_get_nterror(context.raw)
        let ntStatusRawValue = UInt32(bitPattern: ntStatusCode)

        if ntStatusCode != 0 {
            return .ntStatus(
                SMBStatus(rawValue: ntStatusRawValue),
                posixCode: nil,
                operation: operation,
                message: message
            )
        }

        if let status {
            let ntStatus = SMBStatus(rawValue: UInt32(bitPattern: status))
            if ntStatus.isKnown {
                return .ntStatus(ntStatus, posixCode: nil, operation: operation, message: message)
            }
            // status.magnitude, not -status: negating Int32.min (raw NT status 0x80000000) would trap.
            let absolute = status.magnitude
            if absolute > 1024 {
                return .ntStatus(ntStatus, posixCode: nil, operation: operation, message: message)
            }
            return .posix(code: Int32(absolute), operation: operation, message: message)
        }

        return .unknown(operation: operation, message: message)
    }

    /// The error of a raw command that ended with `status`. libsmb2 records nothing on the context for those.
    ///
    /// - Parameter message: What went wrong, or `nil` to say only which status it was.
    static func fromStatus(_ status: SMBStatus, operation: String, message: String? = nil) -> SMBError {
        let name = nterror_to_str(status.rawValue).map(String.init(cString:)) ?? ""
        let code = String(status.rawValue, radix: 16)
        return .ntStatus(
            status,
            posixCode: nil,
            operation: operation,
            message: message ?? "Request failed with (0x\(code)) \(name)"
        )
    }

    /// The POSIX code libsmb2 maps an NT status to, or `nil` when it maps it to none.
    static func mappedPOSIXCode(ntStatus rawValue: UInt32) -> Int32? {
        let code = nterror_to_errno(rawValue)
        // libsmb2 maps success to 0 and STATUS_SHUTDOWN to a negative value.
        return code > 0 ? code : nil
    }
}
