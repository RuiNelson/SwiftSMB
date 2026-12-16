@testable import SwiftSMB
import Foundation
import SMB2
import Testing

// MARK: - SMB.SMBStatus

struct SMBStatusTests {
    @Test("success severity is success") func successSeverityIsSuccess() {
        #expect(SMB.SMBStatus.success.severity == .success)
    }

    @Test("pending severity is success") func pendingSeverityIsSuccess() {
        // 0x0000_0103: bits 30-31 = 0b00 → success per NT status convention
        #expect(SMB.SMBStatus.pending.severity == .success)
    }

    @Test("no more files severity is warning") func noMoreFilesSeverityIsWarning() {
        // 0x8000_0006: bits 30-31 = 0b10 → warning
        #expect(SMB.SMBStatus.noMoreFiles.severity == .warning)
    }

    @Test("buffer overflow severity is warning") func bufferOverflowSeverityIsWarning() {
        // 0x8000_0005
        #expect(SMB.SMBStatus.bufferOverflow.severity == .warning)
    }

    @Test("unsuccessful severity is error") func unsuccessfulSeverityIsError() {
        // 0xC000_0001: bits 30-31 = 0b11 → error
        #expect(SMB.SMBStatus.unsuccessful.severity == .error)
    }

    @Test("no such file severity is error") func noSuchFileSeverityIsError() {
        #expect(SMB.SMBStatus.noSuchFile.severity == .error)
    }

    @Test("access denied severity is error") func accessDeniedSeverityIsError() {
        #expect(SMB.SMBStatus.accessDenied.severity == .error)
    }

    @Test("description contains hex") func descriptionContainsHex() {
        let desc = SMB.SMBStatus.success.description
        #expect(desc.contains("0x"))
        #expect(desc.contains("SMB2_STATUS_SUCCESS"))
    }

    @Test("name matches constant") func nameMatchesConstant() {
        #expect(SMB.SMBStatus.success.name == "SMB2_STATUS_SUCCESS")
        #expect(SMB.SMBStatus.noSuchFile.name == "SMB2_STATUS_NO_SUCH_FILE")
        #expect(SMB.SMBStatus.accessDenied.name == "SMB2_STATUS_ACCESS_DENIED")
        #expect(SMB.SMBStatus.logonFailure.name == "SMB2_STATUS_LOGON_FAILURE")
        #expect(SMB.SMBStatus.objectNameNotFound.name == "SMB2_STATUS_OBJECT_NAME_NOT_FOUND")
    }

    @Test("reparse point statuses have names") func reparsePointStatusesHaveNames() {
        #expect(SMB.SMBStatus(rawValue: 0xC000_0276)?.name == "SMB2_STATUS_IO_REPARSE_TAG_INVALID")
        #expect(SMB.SMBStatus(rawValue: 0xC000_0277)?.name == "SMB2_STATUS_IO_REPARSE_TAG_MISMATCH")
        #expect(SMB.SMBStatus(rawValue: 0xC000_0278)?.name == "SMB2_STATUS_IO_REPARSE_DATA_INVALID")
        #expect(SMB.SMBStatus(rawValue: 0xC000_0279)?.name == "SMB2_STATUS_IO_REPARSE_TAG_NOT_HANDLED")
        #expect(SMB.SMBStatus(rawValue: 0xC000_0280)?.name == "SMB2_STATUS_REPARSE_POINT_NOT_RESOLVED")
        #expect(SMB.SMBStatus(rawValue: 0xC000_0281)?.name == "SMB2_STATUS_DIRECTORY_IS_A_REPARSE_POINT")
    }

    @Test("raw values are unique") func rawValuesAreUnique() {
        let values = SMB.SMBStatus.allCases.map(\.rawValue)
        let unique = Set(values)
        #expect(values.count == unique.count)
    }

    @Test("raw value round trips") func rawValueRoundTrips() {
        for status in SMB.SMBStatus.allCases {
            #expect(SMB.SMBStatus(rawValue: status.rawValue) == status)
        }
    }
}

// MARK: - SMB.SMBStatusSeverity

struct SMBStatusSeverityTests {
    @Test("raw values") func rawValues() {
        #expect(SMB.SMBStatusSeverity.success.rawValue == 0x0000_0000)
        #expect(SMB.SMBStatusSeverity.info.rawValue == 0x4000_0000)
        #expect(SMB.SMBStatusSeverity.warning.rawValue == 0x8000_0000)
        #expect(SMB.SMBStatusSeverity.error.rawValue == 0xC000_0000)
    }
}

// MARK: - Bridge.SMB2NodeType

struct SMB2NodeTypeTests {
    // SMB2_TYPE_FILE = 0, SMB2_TYPE_DIRECTORY = 1, SMB2_TYPE_LINK = 2 (from libsmb2.h)

    @Test("file from raw value") func fileFromRawValue() {
        #expect(Bridge.NodeType(rawValue: 0) == .file)
    }

    @Test("directory from raw value") func directoryFromRawValue() {
        #expect(Bridge.NodeType(rawValue: 1) == .directory)
    }

    @Test("link from raw value") func linkFromRawValue() {
        #expect(Bridge.NodeType(rawValue: 2) == .link)
    }

    @Test("WSL special file types from raw value") func wslSpecialFileTypesFromRawValue() {
        // SMB2_TYPE_FIFO = 3, SMB2_TYPE_CHARDEV = 4, SMB2_TYPE_BLOCKDEV = 5, SMB2_TYPE_SOCKET = 6
        #expect(Bridge.NodeType(rawValue: 3) == .fifo)
        #expect(Bridge.NodeType(rawValue: 4) == .characterDevice)
        #expect(Bridge.NodeType(rawValue: 5) == .blockDevice)
        #expect(Bridge.NodeType(rawValue: 6) == .socket)
    }

    @Test("public node type mirrors the bridge node type") func publicNodeTypeMirrorsBridge() {
        #expect(SMB.NodeType(Bridge.NodeType.fifo) == .fifo)
        #expect(SMB.NodeType(Bridge.NodeType.characterDevice) == .characterDevice)
        #expect(SMB.NodeType(Bridge.NodeType.blockDevice) == .blockDevice)
        #expect(SMB.NodeType(Bridge.NodeType.socket) == .socket)
    }

    @Test("special file types are reported as other items") func specialFileTypesAreOtherItems() {
        #expect(SMB.ItemExistence(.fifo) == .other)
        #expect(SMB.ItemExistence(.characterDevice) == .other)
        #expect(SMB.ItemExistence(.blockDevice) == .other)
        #expect(SMB.ItemExistence(.socket) == .other)
    }

    @Test("unknown from unrecognized raw value") func unknownFromUnrecognizedRawValue() {
        let raw: UInt32 = 99
        switch Bridge.NodeType(rawValue: raw) {
        case let .unknown(value):
            #expect(value == raw)
        default:
            Issue.record("Expected .unknown for raw value \(raw)")
        }
    }
}

// MARK: - Bridge.SMB2ShareKind

struct SMB2ShareKindTests {
    @Test("disk tree from raw value") func diskTreeFromRawValue() {
        #expect(Bridge.ShareKind(rawValue: 0) == .diskTree)
    }

    @Test("print queue from raw value") func printQueueFromRawValue() {
        #expect(Bridge.ShareKind(rawValue: 1) == .printQueue)
    }

    @Test("device from raw value") func deviceFromRawValue() {
        #expect(Bridge.ShareKind(rawValue: 2) == .device)
    }

    @Test("ipc from raw value") func ipcFromRawValue() {
        #expect(Bridge.ShareKind(rawValue: 3) == .ipc)
    }

    @Test("only lower two bits used for kind") func onlyLowerTwoBitsUsedForKind() {
        // rawValue=4 → 4&3=0 → diskTree
        #expect(Bridge.ShareKind(rawValue: 4) == .diskTree)
        // rawValue=5 → 5&3=1 → printQueue
        #expect(Bridge.ShareKind(rawValue: 5) == .printQueue)
        // rawValue=7 → 7&3=3 → ipc
        #expect(Bridge.ShareKind(rawValue: 7) == .ipc)
    }
}

// MARK: - Bridge.SMB2ShareAttributes

struct SMB2ShareAttributesTests {
    @Test("temporary flag") func temporaryFlag() {
        let attrs = Bridge.ShareAttributes(rawShareType: 0x4000_0000)
        #expect(attrs.contains(.temporary))
        #expect(!attrs.contains(.hidden))
    }

    @Test("hidden flag") func hiddenFlag() {
        let attrs = Bridge.ShareAttributes(rawShareType: 0x8000_0000)
        #expect(attrs.contains(.hidden))
        #expect(!attrs.contains(.temporary))
    }

    @Test("both flags") func bothFlags() {
        let attrs = Bridge.ShareAttributes(rawShareType: 0xC000_0000)
        #expect(attrs.contains(.temporary))
        #expect(attrs.contains(.hidden))
    }

    @Test("no flags") func noFlags() {
        let attrs = Bridge.ShareAttributes(rawShareType: 0x0000_0003)
        #expect(!attrs.contains(.temporary))
        #expect(!attrs.contains(.hidden))
    }

    @Test("share is hidden property") func shareIsHiddenProperty() {
        let hidden = Bridge.Share(name: "test$", kind: .diskTree, attributes: [.hidden], remark: nil)
        #expect(hidden.isHidden)
        #expect(!hidden.isTemporary)
    }

    @Test("share is temporary property") func shareIsTemporaryProperty() {
        let temp = Bridge.Share(name: "temp", kind: .diskTree, attributes: [.temporary], remark: nil)
        #expect(temp.isTemporary)
        #expect(!temp.isHidden)
    }
}

// MARK: - Bridge.SMB2OpenFlags

struct SMB2OpenFlagsTests {
    @Test("read only raw value") func readOnlyRawValue() {
        let flags = Bridge.OpenFlags(.readOnly)
        #expect(flags.rawValue == O_RDONLY)
    }

    @Test("write only raw value") func writeOnlyRawValue() {
        let flags = Bridge.OpenFlags(.writeOnly)
        #expect(flags.rawValue == O_WRONLY)
    }

    @Test("read write raw value") func readWriteRawValue() {
        let flags = Bridge.OpenFlags(.readWrite)
        #expect(flags.rawValue == O_RDWR)
    }

    @Test("create option") func createOption() {
        let flags = Bridge.OpenFlags(.writeOnly, options: .create)
        #expect(flags.rawValue == (O_WRONLY | O_CREAT))
    }

    @Test("exclusive option") func exclusiveOption() {
        let flags = Bridge.OpenFlags(.writeOnly, options: [.create, .exclusive])
        #expect(flags.rawValue == (O_WRONLY | O_CREAT | O_EXCL))
    }

    @Test("default is read only") func defaultIsReadOnly() {
        let flags = Bridge.OpenFlags()
        #expect(flags.accessMode == .readOnly)
        #expect(flags.options == [])
    }
}

// MARK: - Bridge.SMB2SecurityMode

struct SMB2SecurityModeTests {
    @Test("option set union") func optionSetUnion() {
        let mode: Bridge.SecurityMode = [.signingEnabled, .signingRequired]
        #expect(mode.contains(.signingEnabled))
        #expect(mode.contains(.signingRequired))
    }

    @Test("signing enabled and required are distinct") func signingEnabledAndRequiredAreDistinct() {
        #expect(Bridge.SecurityMode.signingEnabled != Bridge.SecurityMode.signingRequired)
    }

    @Test("empty mode contains nothing") func emptyModeContainsNothing() {
        let mode = Bridge.SecurityMode()
        #expect(!mode.contains(.signingEnabled))
        #expect(!mode.contains(.signingRequired))
    }
}

// MARK: - Int extension

struct IntExtensionTests {
    @Test func `zero converts`() throws {
        let result = try 0.asUInt32(operation: .smb2Open)
        #expect(result == 0)
    }

    @Test func `uint 32 max converts`() throws {
        let result = try Int(UInt32.max).asUInt32(operation: .smb2Open)
        #expect(result == UInt32.max)
    }

    @Test func `positive value converts`() throws {
        let result = try 1024.asUInt32(operation: .smb2Open)
        #expect(result == 1024)
    }

    @Test("negative throws") func negativeThrows() {
        #expect(throws: SMB.Error.self) {
            try (-1).asUInt32(operation: .smb2Open)
        }
    }

    @Test("int max throws on 64 bit") func intMaxThrowsOn64Bit() {
        // Int.max (9223372036854775807) exceeds UInt32.max on 64-bit platforms
        if Int.max > Int(UInt32.max) {
            #expect(throws: SMB.Error.self) {
                try Int.max.asUInt32(operation: .smb2Open)
            }
        }
    }

    @Test func `error message contains operation`() throws {
        do {
            _ = try (-5).asUInt32(operation: .smb2Open)
            Issue.record("Expected error to be thrown")
        }
        catch let error as SMB.Error {
            #expect(error.operation == "smb2_open")
        }
    }
}

// MARK: - Optional<String> extension

struct OptionalStringExtensionTests {
    @Test("nil calls body with nil pointer") func nilCallsBodyWithNilPointer() {
        let result: Bool = (nil as String?).withOptionalCString { ptr in
            ptr == nil
        }
        #expect(result)
    }

    @Test("non nil calls body with pointer") func nonNilCallsBodyWithPointer() {
        let result: Bool = ("hello" as String?).withOptionalCString { ptr in
            ptr != nil
        }
        #expect(result)
    }

    @Test("non nil passes correct string") func nonNilPassesCorrectString() {
        let result: String = ("hello" as String?).withOptionalCString { ptr in
            ptr.map(String.init(cString:)) ?? ""
        }
        #expect(result == "hello")
    }
}

// MARK: - Bridge.SMB2AuthenticationMethod

struct SMB2AuthenticationMethodTests {
    @Test("cases are distinct") func casesAreDistinct() {
        #expect(Bridge.AuthenticationMethod.automatic != .ntlmssp)
        #expect(Bridge.AuthenticationMethod.automatic != .kerberos)
        #expect(Bridge.AuthenticationMethod.ntlmssp != .kerberos)
    }

    @Test("automatic raw value is zero") func automaticRawValueIsZero() {
        #expect(Bridge.AuthenticationMethod.automatic.rawValue == 0)
    }

    @Test("ntlmssp raw value is one") func ntlmsspRawValueIsOne() {
        #expect(Bridge.AuthenticationMethod.ntlmssp.rawValue == 1)
    }

    @Test("kerberos raw value is two") func kerberosRawValueIsTwo() {
        #expect(Bridge.AuthenticationMethod.kerberos.rawValue == 2)
    }
}

// MARK: - Bridge.SMB2OpenAccessMode

struct SMB2OpenAccessModeTests {
    @Test("readOnly raw value is O_RDONLY") func readonlyRawValueIsO_rdonly() {
        #expect(Bridge.OpenAccessMode.readOnly.rawValue == O_RDONLY)
    }

    @Test("writeOnly raw value is O_WRONLY") func writeonlyRawValueIsO_wronly() {
        #expect(Bridge.OpenAccessMode.writeOnly.rawValue == O_WRONLY)
    }

    @Test("readWrite raw value is O_RDWR") func readwriteRawValueIsO_rdwr() {
        #expect(Bridge.OpenAccessMode.readWrite.rawValue == O_RDWR)
    }
}

// MARK: - Bridge.SMB2OpenOptions

struct SMB2OpenOptionsTests {
    @Test("synchronous raw value is O_SYNC") func synchronousRawValueIsO_sync() {
        #expect(Bridge.OpenOptions.synchronous.rawValue == O_SYNC)
    }

    @Test("create raw value is O_CREAT") func createRawValueIsO_creat() {
        #expect(Bridge.OpenOptions.create.rawValue == O_CREAT)
    }

    @Test("exclusive raw value is O_EXCL") func exclusiveRawValueIsO_excl() {
        #expect(Bridge.OpenOptions.exclusive.rawValue == O_EXCL)
    }

    @Test("combined options raw value") func combinedOptionsRawValue() {
        let options: Bridge.OpenOptions = [.create, .exclusive]
        #expect(options.rawValue == O_CREAT | O_EXCL)
    }
}

// MARK: - Bridge.SMB2ShareEnumerationLevel

struct SMB2ShareEnumerationLevelTests {
    @Test("namesOnly raw value is SMB2_SHARE_INFO_0") func namesonlyRawValueIsShare_info_0() {
        #expect(Bridge.ShareEnumerationLevel.namesOnly.rawValue == SMB2_SHARE_INFO_0)
    }

    @Test("detailed raw value is SMB2_SHARE_INFO_1") func detailedRawValueIsShare_info_1() {
        #expect(Bridge.ShareEnumerationLevel.detailed.rawValue == SMB2_SHARE_INFO_1)
    }

    @Test("full raw value is SMB2_SHARE_INFO_2") func fullRawValueIsShare_info_2() {
        #expect(Bridge.ShareEnumerationLevel.full.rawValue == SMB2_SHARE_INFO_2)
    }
}

// MARK: - SMB.Share full information

struct ShareFullInformationTests {
    @Test("detail maps to the bridge level") func detailMapsToTheBridgeLevel() {
        #expect(SMB.Share.Detail.standard.bridgeValue == .detailed)
        #expect(SMB.Share.Detail.full.bridgeValue == .full)
    }

    @Test("bridge share has no full information by default") func bridgeShareHasNoFullInformationByDefault() {
        let share = Bridge.Share(name: "data", kind: .diskTree, attributes: [], remark: nil)
        #expect(share.path == nil)
        #expect(share.permissions == nil)
        #expect(share.maximumUsers == nil)
        #expect(share.currentUsers == nil)
    }

    @Test("public share leaves full information unset for standard detail")
    func publicShareLeavesFullInformationUnsetForStandardDetail() {
        let share = SMB.Share(Bridge.Share(name: "data", kind: .diskTree, attributes: [], remark: "Data"))
        #expect(share.path == nil)
        #expect(share.permissions == nil)
        #expect(share.maximumUsers == nil)
        #expect(share.currentUsers == nil)
    }

    @Test("public share carries over full information") func publicShareCarriesOverFullInformation() {
        let share = SMB.Share(Bridge.Share(
            name: "data",
            kind: .diskTree,
            attributes: [],
            remark: nil,
            path: #"C:\Data"#,
            permissions: 0x03,
            maximumUsers: 10,
            currentUsers: 2
        ))
        #expect(share.path == #"C:\Data"#)
        #expect(share.permissions == [.read, .write])
        #expect(share.maximumUsers == 10)
        #expect(share.currentUsers == 2)
    }

    @Test("permissions raw values follow the access rights") func permissionsRawValuesFollowTheAccessRights() {
        #expect(SMB.Share.Permissions.read.rawValue == 0x01)
        #expect(SMB.Share.Permissions.write.rawValue == 0x02)
        #expect(SMB.Share.Permissions.create.rawValue == 0x04)
        #expect(SMB.Share.Permissions.execute.rawValue == 0x08)
        #expect(SMB.Share.Permissions.delete.rawValue == 0x10)
        #expect(SMB.Share.Permissions.attributes.rawValue == 0x20)
        #expect(SMB.Share.Permissions.changePermissions.rawValue == 0x40)
        #expect(SMB.Share.Permissions.all.rawValue == 0x7F)
    }

    @Test("permissions debug description lists the rights") func permissionsDebugDescriptionListsTheRights() {
        #expect(SMB.Share.Permissions([.read, .write]).debugDescription == "SMB.Share.Permissions(read, write)")
        #expect(SMB.Share.Permissions([]).debugDescription == "SMB.Share.Permissions([])")
    }

    @Test("share debug description shows full information only when present")
    func shareDebugDescriptionShowsFullInformationOnlyWhenPresent() {
        let standard = SMB.Share(name: "data", kind: .diskTree, remark: "Data")
        #expect(!standard.debugDescription.contains("path"))
        #expect(!standard.debugDescription.contains("currentUsers"))

        let full = SMB.Share(
            name: "data",
            kind: .diskTree,
            remark: "Data",
            path: #"C:\Data"#,
            permissions: [],
            maximumUsers: 5,
            currentUsers: 1
        )
        #expect(full.debugDescription.contains(#"path: C:\Data"#))
        #expect(full.debugDescription.contains("maximumUsers: 5"))
        #expect(full.debugDescription.contains("currentUsers: 1"))
    }

    @Test("detail debug description names the case") func detailDebugDescriptionNamesTheCase() {
        #expect(SMB.Share.Detail.standard.debugDescription == "SMB.Share.Detail.standard")
        #expect(SMB.Share.Detail.full.debugDescription == "SMB.Share.Detail.full")
    }
}

// MARK: - Share enumeration errors

struct ShareEnumErrorTests {
    @Test("access denied maps to the access denied status") func accessDeniedMapsToTheAccessDeniedStatus() {
        let error = Bridge.shareEnumError(werror: 5, operation: "smb2_share_enum_sync")
        #expect(error == .ntStatus(
            .accessDenied,
            posixCode: nil,
            operation: "smb2_share_enum_sync",
            message: "NetrShareEnum failed with WERROR 0x00000005"
        ))
    }

    @Test("other Win32 errors keep their code in the message") func otherWin32ErrorsKeepTheirCodeInTheMessage() {
        // ERROR_INVALID_LEVEL, which a server that does not implement SHARE_INFO_2 returns.
        let error = Bridge.shareEnumError(werror: 124, operation: "smb2_share_enum_sync")
        #expect(error == .unknown(
            operation: "smb2_share_enum_sync",
            message: "NetrShareEnum failed with WERROR 0x0000007C"
        ))
    }
}

// MARK: - SMB.Error

struct SMBErrorTests {
    @Test("contextCreationFailed has no operation") func contextcreationfailedHasNoOperation() {
        let error = SMB.Error.contextCreationFailed
        #expect(error.operation == nil)
        #expect(error.description == "Failed to create SMB context")
    }

    @Test("invalidArgument has operation and message") func invalidargumentHasOperationAndMessage() {
        let error = SMB.Error.invalidArgument(
            cause: .invalidShareName("bad input"),
            onOperation: .smb2ConnectShare
        )
        #expect(error.operation == "smb2_connect_share")
        #expect(error.message == "Invalid share name 'bad input'")
        #expect(error.description.contains("Invalid argument"))
        #expect(error.description.contains("smb2_connect_share"))
        #expect(error.description.contains("Invalid share name 'bad input'"))
    }

    @Test("posix error has operation") func posixErrorHasOperation() {
        let error = SMB.Error.posix(code: POSIXErrorCode.EPERM.rawValue, operation: "smb2_open", message: "detail")
        #expect(error.operation == "smb2_open")
        #expect(error.posixErrorLocalizedDescription == POSIXError(.EPERM).localizedDescription)
        #expect(error.description.contains("POSIX error"))
        #expect(error.description.contains(POSIXError(.EPERM).localizedDescription))
        #expect(error.description.contains("smb2_open"))
    }

    @Test("unknown error has operation") func unknownErrorHasOperation() {
        let error = SMB.Error.unknown(operation: "smb2_connect", message: "")
        #expect(error.operation == "smb2_connect")
        #expect(error.description.contains("Unknown SMB error"))
    }

    @Test("ntStatus error has operation") func ntstatusErrorHasOperation() {
        let error = SMB.Error.ntStatus(.noSuchFile, posixCode: nil, operation: "smb2_stat", message: "")
        #expect(error.operation == "smb2_stat")
        #expect(error.description.contains("SMB2_STATUS_NO_SUCH_FILE"))
    }

    @Test("posixCode maps every case to a POSIX code") func posixCodeMapsEveryCase() {
        #expect(SMB.Error.contextCreationFailed.posixCode == ENOMEM)
        #expect(SMB.Error.operationRequestedAfterConnectionClosed.posixCode == ENOTCONN)
        #expect(SMB.Error.invalidArgument(cause: .invalidShareName("x"), onOperation: .smb2ConnectShare)
            .posixCode == EINVAL)
        #expect(SMB.Error.posix(code: EEXIST, operation: "smb2_open", message: "").posixCode == EEXIST)
        #expect(SMB.Error.unknownPOSIX(code: 4242, operation: "smb2_open", message: "").posixCode == 4242)
        #expect(SMB.Error.unknown(operation: "smb2_connect", message: "").posixCode == nil)
    }

    @Test("posixCode maps SMB statuses like libsmb2") func posixCodeMapsStatusesLikeLibsmb2() {
        #expect(SMB.Error.ntStatus(.objectNameNotFound, posixCode: nil, operation: "smb2_open", message: "")
            .posixCode == ENOENT)
        #expect(SMB.Error.ntStatus(.accessDenied, posixCode: nil, operation: "smb2_open", message: "")
            .posixCode == EACCES)
        // An attached POSIX code wins over the mapped one.
        #expect(SMB.Error.ntStatus(.accessDenied, posixCode: EPERM, operation: "smb2_open", message: "")
            .posixCode == EPERM)
        // libsmb2 maps statuses it doesn't know to EIO.
        #expect(SMB.Error.unknownNTStatus(rawValue: 0xC0FF_FFFF, posixCode: nil, operation: "smb2_open", message: "")
            .posixCode == EIO)
    }
}

// MARK: - Path validation

struct SMBPathValidationTests {
    @Test("validates share relative paths using PathWorks") func validatesShareRelativePathsUsingPathworks() throws {
        func validate(_ path: String, allowRoot: Bool = false, _ validation: SMB.Configuration.PathValidation = .smb)
        throws -> String {
            try SMB.validatePath(path, operation: .smb2Open, allowRoot: allowRoot, validation: validation)
        }

        #expect(try validate("dir/file.txt") == "dir/file.txt")
        #expect(try validate("/dir/file.txt") == "dir/file.txt")
        #expect(try validate("//dir/file.txt") == "dir/file.txt")
        #expect(try validate("", allowRoot: true) == "")
        #expect(try validate("/", allowRoot: true) == "")
        #expect(try validate("dir/CON.txt") == "dir/CON.txt")

        #expect(throws: SMB.Error.self) {
            try validate("dir/bad:name.txt")
        }
        #expect(throws: SMB.Error.self) {
            try validate("dir/CON.txt", .ntfsOverSMB)
        }
        #expect(throws: SMB.Error.self) {
            try validate("")
        }
    }

    @Test("validates share names using PathWorks") func validatesShareNamesUsingPathworks() throws {
        try SMB.validateShareName("public", operation: .smb2Open)
        try SMB.validateShareName("IPC$", operation: .smb2Open)
        try SMB.validateShareName("Olena's Music", operation: .smb2Open)

        #expect(throws: SMB.Error.self) {
            try SMB.validateShareName("", operation: .smb2Open)
        }
        #expect(throws: SMB.Error.self) {
            try SMB.validateShareName("public/private", operation: .smb2Open)
        }
        #expect(throws: SMB.Error.self) {
            try SMB.validateShareName("bad:name", operation: .smb2Open)
        }
    }
}

// MARK: - Bridge.OpLockLevel

struct SMB2OpLockLevelTests {
    @Test("none raw value is 0x00") func noneRawValueIsZero() {
        #expect(Bridge.OpLockLevel.none.rawValue == 0x00)
    }

    @Test("levelII raw value is 0x01") func levelIIRawValueIsOne() {
        #expect(Bridge.OpLockLevel.levelII.rawValue == 0x01)
    }

    @Test("exclusive raw value is 0x08") func exclusiveRawValueIsEight() {
        #expect(Bridge.OpLockLevel.exclusive.rawValue == 0x08)
    }

    @Test("batch raw value is 0x09") func batchRawValueIsNine() {
        #expect(Bridge.OpLockLevel.batch.rawValue == 0x09)
    }

    @Test("lease raw value is 0xFF") func leaseRawValueIsFF() {
        #expect(Bridge.OpLockLevel.lease.rawValue == 0xFF)
    }
}

// MARK: - Bridge.LeaseState

struct SMB2LeaseStateTests {
    @Test("readCaching raw value is 0x01") func readCachingRawValue() {
        #expect(Bridge.LeaseState.readCaching.rawValue == 0x01)
    }

    @Test("handleCaching raw value is 0x02") func handleCachingRawValue() {
        #expect(Bridge.LeaseState.handleCaching.rawValue == 0x02)
    }

    @Test("writeCaching raw value is 0x04") func writeCachingRawValue() {
        #expect(Bridge.LeaseState.writeCaching.rawValue == 0x04)
    }

    @Test("combined lease state") func combinedLeaseState() {
        let state: Bridge.LeaseState = [.readCaching, .handleCaching, .writeCaching]
        #expect(state.rawValue == 0x07)
        #expect(state.contains(.readCaching))
        #expect(state.contains(.handleCaching))
        #expect(state.contains(.writeCaching))
    }

    @Test("empty lease state") func emptyLeaseState() {
        let state = Bridge.LeaseState()
        #expect(state.rawValue == 0)
        #expect(state.isEmpty)
    }
}

// MARK: - SMB.File.OpLock

struct SMBFileOpLockTests {
    @Test("none case equality") func noneCaseEquality() {
        #expect(SMB.File.OpLock.none == .none)
    }

    @Test("levelII case equality") func levelIICaseEquality() {
        #expect(SMB.File.OpLock.levelII == .levelII)
    }

    @Test("exclusive case equality") func exclusiveCaseEquality() {
        #expect(SMB.File.OpLock.exclusive == .exclusive)
    }

    @Test("batch case equality") func batchCaseEquality() {
        #expect(SMB.File.OpLock.batch == .batch)
    }

    @Test("lease with state equality") func leaseWithStateEquality() {
        #expect(SMB.File.OpLock.lease(.readCaching) == .lease(.readCaching))
    }

    @Test("lease with different states are not equal") func leaseWithDifferentStatesAreNotEqual() {
        #expect(SMB.File.OpLock.lease(.readCaching) != .lease(.writeCaching))
    }

    @Test("different oplock levels are not equal") func differentOpLockLevelsAreNotEqual() {
        #expect(SMB.File.OpLock.none != .levelII)
        #expect(SMB.File.OpLock.exclusive != .batch)
        #expect(SMB.File.OpLock.none != .lease(.readCaching))
    }
}

// MARK: - SMB.File.LeaseState

struct SMBFileLeaseStateTests {
    @Test("public lease state readCaching raw value") func publicLeaseStateReadCaching() {
        #expect(SMB.File.LeaseState.readCaching.rawValue == 0x01)
    }

    @Test("public lease state handleCaching raw value") func publicLeaseStateHandleCaching() {
        #expect(SMB.File.LeaseState.handleCaching.rawValue == 0x02)
    }

    @Test("public lease state writeCaching raw value") func publicLeaseStateWriteCaching() {
        #expect(SMB.File.LeaseState.writeCaching.rawValue == 0x04)
    }

    @Test("public lease state combines") func publicLeaseStateCombines() {
        let state: SMB.File.LeaseState = [.readCaching, .writeCaching]
        #expect(state.rawValue == 0x05)
        #expect(state.contains(.readCaching))
        #expect(state.contains(.writeCaching))
        #expect(!state.contains(.handleCaching))
    }

    @Test("bridge value maps correctly") func bridgeValueMapsCorrectly() {
        let state: SMB.File.LeaseState = [.readCaching, .handleCaching]
        let bridge = state.bridgeValue
        #expect(bridge.rawValue == 0x03)
        #expect(bridge.contains(.readCaching))
        #expect(bridge.contains(.handleCaching))
    }
}

struct SMBServerAddressTests {
    @Test("hostname without port") func hostnameWithoutPort() {
        #expect(SMB.Server(host: "example.test").address == "example.test")
    }

    @Test("hostname with port") func hostnameWithPort() {
        #expect(SMB.Server(host: "example.test", port: 44445).address == "example.test:44445")
    }

    @Test("embedded host:port passes through unchanged") func embeddedHostPort() {
        #expect(SMB.Server(host: "example.test:44445").address == "example.test:44445")
    }

    @Test("bare IPv6 host is bracketed even without a port") func bareIPv6WithoutPort() {
        #expect(SMB.Server(host: "fe80::1").address == "[fe80::1]")
    }

    @Test("bare IPv6 host with port") func bareIPv6WithPort() {
        #expect(SMB.Server(host: "fe80::1", port: 44445).address == "[fe80::1]:44445")
    }

    @Test("pre-bracketed IPv6 host is not double-bracketed") func bracketedIPv6() {
        #expect(SMB.Server(host: "[fe80::1]").address == "[fe80::1]")
        #expect(SMB.Server(host: "[fe80::1]", port: 44445).address == "[fe80::1]:44445")
    }
}

struct SMBServerStringTests {
    @Test("parses host, host:port and IPv6 forms") func parsesForms() {
        #expect(SMB.Server("example.test") == SMB.Server(host: "example.test"))
        #expect(SMB.Server("192.168.1.1:4445") == SMB.Server(host: "192.168.1.1", port: 4445))
        #expect(SMB.Server("[fe80::1]") == SMB.Server(host: "fe80::1"))
        #expect(SMB.Server("[fe80::1]:445") == SMB.Server(host: "fe80::1", port: 445))
        #expect(SMB.Server("fe80::1") == SMB.Server(host: "fe80::1"))
    }

    @Test("parses IPv6 zones, with a port only in brackets") func parsesZones() {
        #expect(SMB.Server("fe80::1%en0") == SMB.Server(host: "fe80::1%en0"))
        #expect(SMB.Server("[fe80::1%en0]:445") == SMB.Server(host: "fe80::1%en0", port: 445))
        #expect(SMB.Server("fe80::1%en0:445") == nil)
    }

    @Test("accepts every text form of a bare IPv6 address") func acceptsIPv6Addresses() {
        for string in [
            "::",
            "::1",
            "fe80::",
            "2001:DB8::a:b",
            "1:2:3:4:5:6:7:8",
            "1:2:3:4:5:6:7::",
            "::2:3:4:5:6:7:8",
            "::ffff:192.168.1.1",
            "1:2:3:4:5:6:192.168.1.1",
        ] {
            #expect(SMB.Server(string) == SMB.Server(host: string), "\(string)")
        }
    }

    @Test("rejects text with several colons that is not an IPv6 address") func rejectsInvalidIPv6Addresses() {
        for string in [
            "192.168.1.1:4445:1",
            "10.0.0.5::445",
            "1:2:3",
            "dead::beef::1",
            ":::",
            "1:2:",
            ":1:2",
            "1:2:3:4:5:6:7:8:9",
            "1:2:3:4:5:6:7:8::",
            "12345::",
            "::1.2.3.256",
            "::1.2.3",
            "1.2.3.4::",
            "１::２",
            "fe80::1%",
        ] {
            #expect(SMB.Server(string) == nil, "\(string)")
        }
    }

    @Test("accepts only IPv6 addresses in brackets") func acceptsOnlyIPv6InBrackets() {
        for string in ["[a:1]", "[files.example.test:445]", "[host]", "[host]:445", "[192.168.1.1]", "[%en0]"] {
            #expect(SMB.Server(string) == nil, "\(string)")
        }
    }

    @Test("rejects characters that no host has") func rejectsInvalidHostCharacters() {
        for string in [
            "host]",
            "host]:445",
            "host/share",
            "\\\\host\\share",
            "user@host",
            "host\0",
            "host\u{7F}:445",
            "fe80::1%en/0",
        ] {
            #expect(SMB.Server(string) == nil, "\(string.debugDescription)")
        }
        #expect(SMB.Server("my_host-1.example.test") == SMB.Server(host: "my_host-1.example.test"))
        #expect(SMB.Server("servidor-é.example.test:445") == SMB.Server(host: "servidor-é.example.test", port: 445))
    }

    @Test("parses the domain") func parsesDomain() {
        #expect(SMB.Server("CORP;example.test") == SMB.Server(host: "example.test", domain: "CORP"))
        #expect(SMB.Server("CORP;[fe80::1]:445") == SMB.Server(host: "fe80::1", port: 445, domain: "CORP"))
        #expect(SMB.Server("a%3Bb%3Ac%2Fd%25e;h")?.domain == "a;b:c/d%e")
        #expect(SMB.Server("caf%C3%A9;h")?.domain == "café")
        #expect(SMB.Server("100%;h")?.domain == "100%")
        #expect(SMB.Server("\u{FFFD};h")?.domain == "\u{FFFD}")
        #expect(SMB.Server("%FF;h") == nil)
        #expect(SMB.Server("caf%C3;h") == nil)
        #expect(SMB.Server(";h")?.domain == "")
        #expect(SMB.Server("h")?.domain == nil)
    }

    @Test("rejects malformed strings") func rejectsMalformed() {
        for string in [
            "",
            ":445",
            "host:",
            "host:0",
            "host:65536",
            "host:abc",
            "host:-1",
            "host:+1",
            "host:١٢٣",
            "[fe80::1",
            "[fe80::1]x",
            "[]",
            "[fe80::1]:",
            "ho st",
            "host:1:2x",
            "a[b]",
            "CORP;",
            "a;b;c",
        ] {
            #expect(SMB.Server(string) == nil, "\(string)")
        }
    }

    // U+0600 joins the character after it, and U+0301 the one before it, into a single `Character`.
    @Test("finds delimiters next to characters that join them") func findsJoinedDelimiters() {
        #expect(SMB.Server("CORP\u{600};h") == SMB.Server(host: "h", domain: "CORP\u{600}"))
        #expect(SMB.Server("CORP;\u{301}h") == SMB.Server(host: "\u{301}h", domain: "CORP"))
        #expect(SMB.Server("h\u{600}:445") == SMB.Server(host: "h\u{600}", port: 445))
        #expect(SMB.Server("[fe80::1%en0\u{600}]:445") == SMB.Server(host: "fe80::1%en0\u{600}", port: 445))
        #expect(SMB.Server("CORP;h\u{600};x") == nil)
        #expect(SMB.Server("h\u{600} x") == nil)
        #expect(SMB.Server("h:\u{301}x:\u{301}y") == nil)
        #expect(SMB.Server("fe80::1%en0\u{600}:445") == nil)
    }

    @Test("description round-trips") func descriptionRoundTrips() {
        for string in [
            "example.test",
            "192.168.1.1:4445",
            "[fe80::1]",
            "[fe80::1]:445",
            "CORP;example.test:445",
            ";example.test",
            "a%3Bb%3Ac%2Fd%25e;[fe80::1]",
        ] {
            #expect(SMB.Server(string)?.description == string)
        }
    }

    @Test("the description of an invalid server is not read back") func invalidServersAreNotReadBack() {
        let servers = [
            SMB.Server(host: ""),
            SMB.Server(host: "ho st"),
            SMB.Server(host: "a:b:c"),
            SMB.Server(host: "example.test", port: 0),
            SMB.Server(host: "example.test", port: -1),
            SMB.Server(host: "example.test", port: 70000),
            SMB.Server(host: "example.test:445", port: 445),
            SMB.Server(host: "192.168.1.1:445", port: 445),
            SMB.Server(host: "[fe80::1]:445", port: 445),
        ]
        for server in servers {
            #expect(SMB.Server(server.description) == nil, "\(server.description)")
        }
    }

    @Test("every field survives a round trip") func fieldsSurviveRoundTrip() {
        let servers = [
            SMB.Server(host: "example.test"),
            SMB.Server(host: "example.test", port: 445),
            SMB.Server(host: "fe80::1", port: 445, domain: "CORP"),
            SMB.Server(host: "example.test", domain: ""),
            SMB.Server(host: "example.test", domain: "we;ird:do/main%41 é"),
            SMB.Server(host: "example.test", domain: "CORP\u{600}"),
            SMB.Server(host: "example.test", domain: ";\u{301}:\u{301}%\u{301}"),
            SMB.Server(host: "\u{301}example.test", domain: "CORP"),
        ]
        for server in servers {
            #expect(SMB.Server(server.description) == server, "\(server.description)")
        }
    }
}

// MARK: - SMB.FilesystemStat

struct SMBFilesystemStatTests {
    private func filesystemStat(blockSize: UInt32, freeBlocks: UInt64, availableBlocks: UInt64) -> SMB.FilesystemStat {
        var raw = smb2_statvfs()
        raw.f_bsize = blockSize
        raw.f_frsize = blockSize
        raw.f_bfree = freeBlocks
        raw.f_bavail = availableBlocks
        return .init(Bridge.VFSStat(raw))
    }

    @Test("byte counts multiply blocks by block size") func byteCountsMultiplyBlocksByBlockSize() {
        let stat = filesystemStat(blockSize: 4096, freeBlocks: 10, availableBlocks: 5)

        #expect(stat.freeBytes == 40960)
        #expect(stat.availableBytes == 20480)
    }

    @Test("byte counts saturate instead of trapping on overflow") func byteCountsSaturateOnOverflow() {
        let stat = filesystemStat(blockSize: 4096, freeBlocks: .max, availableBlocks: .max / 2)

        #expect(stat.freeBytes == .max)
        #expect(stat.availableBytes == .max)
    }
}

// MARK: - SMB.Stat attributes and reparse tag

struct StatAttributesTests {
    private func makeStat(attributes: UInt32, reparseTag: UInt32) -> SMB.Stat {
        var raw = smb2_stat_64()
        raw.smb2_attributes = attributes
        raw.smb2_reparse_tag = reparseTag
        return .init(Bridge.Stat(raw))
    }

    @Test("attributes are copied from the raw stat") func attributesAreCopied() {
        let stat = makeStat(attributes: 0x0000_0010 | 0x0000_0002, reparseTag: 0)
        #expect(stat.attributes == [.directory, .hidden])
    }

    @Test("reparse tag is reported for a reparse point") func reparseTagIsReported() {
        let stat = makeStat(attributes: SMB.FileAttributes.reparsePoint.rawValue, reparseTag: 0xA000_000C)
        #expect(stat.reparseTag == 0xA000_000C)
    }

    @Test("reparse tag is nil when the item is not a reparse point") func reparseTagIsNilWithoutReparseAttribute() {
        let stat = makeStat(attributes: 0x0000_0020, reparseTag: 0xA000_000C)
        #expect(stat.reparseTag == nil)
    }

    @Test("reparse tag is nil when the server did not report one") func reparseTagIsNilWhenZero() {
        let stat = makeStat(attributes: SMB.FileAttributes.reparsePoint.rawValue, reparseTag: 0)
        #expect(stat.reparseTag == nil)
    }
}

// MARK: - SMB.Connection link target lookup

struct LinkTargetLookupTests {
    private func lookup(_ target: String, from linkPath: String, isAbsolute: Bool = false) -> String? {
        SMB.Connection.linkTargetLookupPath(target: target, linkPath: linkPath, isAbsolute: isAbsolute)
    }

    @Test("relative target resolves against the link's directory") func relativeTarget() {
        #expect(lookup("hello.txt", from: "dir/link") == "dir/hello.txt")
        #expect(lookup("sub/hello.txt", from: "dir/link") == "dir/sub/hello.txt")
    }

    @Test("relative target of a link at the share root") func relativeTargetAtRoot() {
        #expect(lookup("hello.txt", from: "link") == "hello.txt")
    }

    @Test("parent segments are resolved") func parentSegments() {
        #expect(lookup("../other/file", from: "a/b/link") == "a/other/file")
        #expect(lookup("./file", from: "a/link") == "a/file")
    }

    @Test("backslashes are separators") func backslashes() {
        #expect(lookup("..\\other\\file", from: "a/b/link") == "a/other/file")
    }

    @Test("a leading separator looks the target up from the share root") func leadingSeparator() {
        #expect(lookup("/foo/bar", from: "a/b/link") == "foo/bar")
        #expect(lookup("\\foo\\bar", from: "a/b/link") == "foo/bar")
    }

    @Test("isAbsolute looks a relative-looking target up from the share root") func forcedAbsolute() {
        #expect(lookup("foo/bar", from: "a/b/link", isAbsolute: true) == "foo/bar")
    }

    @Test("a drive-letter path cannot be looked up") func driveLetter() {
        #expect(lookup("C:\\data", from: "link") == nil)
        #expect(lookup("c:/data", from: "link") == nil)
    }

    @Test("a target above the share root cannot be looked up") func escapesShareRoot() {
        #expect(lookup("../../x", from: "a/link") == nil)
        #expect(lookup("../x", from: "link") == nil)
    }
}

// MARK: - SMB.Stat times before 1970

@Suite("SMB.Stat times before 1970")
struct StatPre1970Tests {
    @Test("negative seconds from libsmb2 come out as dates before 1970")
    func negativeSeconds() {
        // 1960-01-01T00:00:00Z. libsmb2 7.0.0 stores the negative `time_t` in the `uint64_t` field.
        let seconds: Int64 = -315_619_200
        var raw = smb2_stat_64()
        raw.smb2_mtime = UInt64(bitPattern: seconds)
        raw.smb2_mtime_nsec = 500_000_000
        raw.smb2_btime = UInt64(bitPattern: seconds)

        let stat = SMB.Stat(Bridge.Stat(raw))

        #expect(stat.modificationTimeSeconds == seconds)
        #expect(stat.birthTimeSeconds == seconds)
        let expectedModification = Date(timeIntervalSince1970: -315_619_199.5)
        #expect(stat.modificationTime == expectedModification)
        #expect(stat.birthTime == Date(timeIntervalSince1970: -315_619_200))
    }
}
