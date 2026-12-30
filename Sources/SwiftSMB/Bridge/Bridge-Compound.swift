#if canImport(Android)
    import Android
#endif
import Foundation
import SMB2
import SMB2.Raw

// Requests that travel together: the first one opens an item, the next ones act on what it opened, and usually the last
// one closes it, all in one round trip (MS-SMB2 3.2.4.1.4). libsmb2's own functions each send a fixed compound; this
// builds the ones they cannot express.

extension Bridge {
    // MARK: - Opening an Item

    /// Rights to an item (MS-SMB2 2.2.13.1).
    struct AccessRights: OptionSet, Hashable, Sendable {
        let rawValue: UInt32

        /// For a directory, listing it.
        static let readData = AccessRights(rawValue: UInt32(SMB2_FILE_READ_DATA))
        static let writeData = AccessRights(rawValue: UInt32(SMB2_FILE_WRITE_DATA))
        static let readExtendedAttributes = AccessRights(rawValue: UInt32(SMB2_FILE_READ_EA))
        static let writeExtendedAttributes = AccessRights(rawValue: UInt32(SMB2_FILE_WRITE_EA))
        static let readAttributes = AccessRights(rawValue: UInt32(SMB2_FILE_READ_ATTRIBUTES))
        static let writeAttributes = AccessRights(rawValue: UInt32(SMB2_FILE_WRITE_ATTRIBUTES))
        static let delete = AccessRights(rawValue: UInt32(SMB2_DELETE))
        static let readControl = AccessRights(rawValue: UInt32(SMB2_READ_CONTROL))
        static let writeDACL = AccessRights(rawValue: UInt32(SMB2_WRITE_DACL))
        static let writeOwner = AccessRights(rawValue: UInt32(SMB2_WRITE_OWNER))
        static let synchronize = AccessRights(rawValue: UInt32(SMB2_SYNCHRONIZE))
    }

    /// What other opens of an item may do while it is open (MS-SMB2 2.2.13).
    struct ShareAccess: OptionSet, Hashable, Sendable {
        let rawValue: UInt32

        static let read = ShareAccess(rawValue: UInt32(SMB2_FILE_SHARE_READ))
        static let write = ShareAccess(rawValue: UInt32(SMB2_FILE_SHARE_WRITE))
        static let delete = ShareAccess(rawValue: UInt32(SMB2_FILE_SHARE_DELETE))

        static let all: ShareAccess = [.read, .write, .delete]
    }

    /// What an open does depending on whether the item exists (MS-SMB2 2.2.13).
    enum CreateDisposition: UInt32, Equatable, Sendable {
        case openExisting = 1
        case createNew = 2
        case openOrCreate = 3
        case truncateExisting = 4
        case createOrTruncate = 5
    }

    /// Options of an open (MS-SMB2 2.2.13).
    struct CreateOptions: OptionSet, Hashable, Sendable {
        let rawValue: UInt32

        /// The item must be a directory.
        static let directoryFile = CreateOptions(rawValue: UInt32(SMB2_FILE_DIRECTORY_FILE))
        /// The item must not be a directory.
        static let nonDirectoryFile = CreateOptions(rawValue: UInt32(SMB2_FILE_NON_DIRECTORY_FILE))
        static let noIntermediateBuffering = CreateOptions(rawValue: UInt32(SMB2_FILE_NO_INTERMEDIATE_BUFFERING))
        /// A link is opened itself, and not what it leads to.
        static let openReparsePoint = CreateOptions(rawValue: UInt32(SMB2_FILE_OPEN_REPARSE_POINT))
    }

    /// Something an open asks for, or answers, besides the rest of its fields (MS-SMB2 2.2.13.2 and 2.2.14.2).
    struct CreateContext: Equatable, Sendable {
        /// The four letters that tell what the context is about.
        enum Name: String, Sendable {
            /// A lease on the file.
            case lease = "RqLs"
            /// The rights the user has to the item.
            case maximalAccess = "MxAc"
            /// The item as it was in a snapshot.
            case timeWarp = "TWrp"
        }

        /// The bytes before the data: a header of 16 bytes, and the name, padded.
        private static let dataOffset = 24

        let name: Name
        var data = Data()

        /// Encodes `contexts` as a chain, each aligned to 8 bytes.
        static func encode(_ contexts: [CreateContext]) -> Data {
            var chain = Data()
            for (index, context) in contexts.enumerated() {
                let length = dataOffset + context.data.count
                let paddedLength = (length + 7) & ~7
                let isLast = index == contexts.count - 1
                chain.appendLittleEndian(UInt32(isLast ? 0 : paddedLength))
                chain.appendLittleEndian(UInt16(16))
                chain.appendLittleEndian(UInt16(4))
                chain.appendLittleEndian(UInt16(0))
                chain.appendLittleEndian(UInt16(context.data.isEmpty ? 0 : dataOffset))
                chain.appendLittleEndian(UInt32(context.data.count))
                chain.append(contentsOf: context.name.rawValue.utf8)
                chain.appendLittleEndian(UInt32(0))
                chain.append(context.data)
                chain.append(Data(count: isLast ? 0 : paddedLength - length))
            }
            return chain
        }

        /// Decodes the contexts of a reply, leaving out those SwiftSMB does not know.
        static func decode(_ reply: ReplyReader) throws -> [CreateContext] {
            var contexts: [CreateContext] = []
            try reply.forEachEntry(minimumLength: 16) { offset in
                let nameBytes = try reply.bytes(
                    at: offset + Int(reply.integer(at: offset + 4, as: UInt16.self)),
                    count: Int(reply.integer(at: offset + 6, as: UInt16.self))
                )
                let data = try reply.bytes(
                    at: offset + Int(reply.integer(at: offset + 10, as: UInt16.self)),
                    count: reply.length(at: offset + 12)
                )
                if let name = Name(rawValue: String(decoding: nameBytes, as: UTF8.self)) {
                    contexts.append(CreateContext(name: name, data: Data(data)))
                }
            }
            return contexts
        }
    }

    /// What a compound opens, and how.
    struct OpenRequest: Equatable, Sendable {
        var path: String
        var access: AccessRights
        var sharing: ShareAccess = .all
        var disposition: CreateDisposition = .openExisting
        var options: CreateOptions = []
        var opLockLevel: OpLockLevel = .none
        var contexts: [CreateContext] = []
    }

    /// What tells a file from another one that takes its place, or from itself after a change.
    struct FileVersion: Equatable, Sendable {
        let size: FileSize
        let creationTime: FileTime
        let modificationTime: FileTime
        let changeTime: FileTime
    }

    /// What the server answered to an open (MS-SMB2 2.2.14).
    struct OpenReply: Equatable, Sendable {
        let fileID: FileID
        let version: FileVersion
        let contexts: [CreateContext]

        /// The data of the context named `name`, or `nil` when the server sent none.
        func data(of name: CreateContext.Name) -> Data? {
            contexts.first { $0.name == name }?.data
        }
    }

    // MARK: - Information Classes

    /// The file information classes a compound can query or set (MS-FSCC 2.4).
    enum FileInformation: UInt8, Equatable, Sendable {
        case basic = 0x04
        case disposition = 0x0D
        case all = 0x12
        case stream = 0x16
        case attributeTag = 0x23
        case rename = 0x0A
        case link = 0x0B
        case endOfFile = 0x14
        case normalizedName = 0x30
    }

    /// The parts of a security descriptor to query or set (MS-SMB2 2.2.37).
    struct SecurityInformation: OptionSet, Hashable, Sendable {
        let rawValue: UInt32

        static let owner = SecurityInformation(rawValue: UInt32(SMB2_OWNER_SECURITY_INFORMATION))
        static let group = SecurityInformation(rawValue: UInt32(SMB2_GROUP_SECURITY_INFORMATION))
        static let discretionaryAccessControlList = SecurityInformation(
            rawValue: UInt32(SMB2_DACL_SECURITY_INFORMATION)
        )
    }

    /// An information class to query or set (MS-SMB2 2.2.37 and 2.2.39).
    enum InformationClass: Equatable, Sendable {
        case file(FileInformation)
        case filesystem(FilesystemInformation)
        case security(SecurityInformation)

        fileprivate var infoType: UInt8 {
            switch self {
            case .file: UInt8(SMB2_0_INFO_FILE)
            case .filesystem: UInt8(SMB2_0_INFO_FILESYSTEM)
            case .security: UInt8(SMB2_0_INFO_SECURITY)
            }
        }

        fileprivate var infoClass: UInt8 {
            switch self {
            case let .file(information): information.rawValue
            case let .filesystem(information): information.rawValue
            case .security: 0
            }
        }

        fileprivate var additionalInformation: UInt32 {
            switch self {
            case .file, .filesystem: 0
            case let .security(information): information.rawValue
            }
        }
    }

    /// The control codes a compound can send (MS-FSCC 2.3 and MS-SMB2 2.2.31).
    enum ControlCode: UInt32, Equatable, Sendable {
        case setSparse = 0x0009_00C4
        case setZeroData = 0x0009_80C8
        case queryAllocatedRanges = 0x0009_40CF
        case getReparsePoint = 0x0009_00A8
        case enumerateSnapshots = 0x0014_4064
    }

    // MARK: - Compounds

    /// Requests about one item that are sent together and answered in one round trip.
    ///
    /// Build it on the context queue: ``open(_:)`` opens the item, unless the compound is about a file that is open
    /// already, and each of the other methods adds a request that acts on it. They return its ``Answer``. Then either
    /// ``run()`` it, alone on the queue, or ``send(completion:)`` it from an overlapped request, and read the answers
    /// once it has finished. A compound that is dropped before that frees what it built.
    ///
    /// A required request that the server refuses, or whose reply cannot be decoded, makes the compound fail with that
    /// error, the first one if there are several: when the open fails, the server fails the rest with it.
    final class Compound {
        /// What the server answered to a request. Read it once the compound has finished.
        final class Answer<Value> {
            private let operation: String
            fileprivate var result: Result<Value, any Error>?

            init(operation: String, result: Result<Value, any Error>? = nil) {
                self.operation = operation
                self.result = result
            }

            /// Returns the answer, or throws what the request failed with.
            func get() throws -> Value {
                guard let result else {
                    throw SMBError.unknown(operation: operation, message: "The request has no answer yet")
                }
                return try result.get()
            }
        }

        /// A request of the compound, which libsmb2 finds again through its callback data.
        private final class Request {
            unowned let compound: Compound
            /// Hands the request its reply, and throws the error the compound fails with if there is one.
            let receive: (SMBStatus, UnsafeMutableRawPointer?) throws -> Void

            init(compound: Compound, receive: @escaping (SMBStatus, UnsafeMutableRawPointer?) throws -> Void) {
                self.compound = compound
                self.receive = receive
            }
        }

        /// The link that made the open fail with ``SMBStatus/stoppedOnSymlink``, once the compound has finished. The
        /// open of what it leads to is another compound.
        private(set) var linkOnPath: LinkOnPath?

        let context: Context
        /// The operation reported in the errors.
        let operation: String
        /// The file the requests name: an open one, or the one that the first request opens.
        private let fileID: FileID
        /// The first request, chained to the others, until libsmb2 takes them.
        private var head: UnsafeMutablePointer<smb2_pdu>?
        private var requests: [Request] = []
        private var answered: [Request] = []
        /// Data that libsmb2 sends from where it is, freed with the compound.
        private var inputs: [UnsafeMutableRawBufferPointer] = []
        /// Whether a request of the compound closes what it opened.
        private var closesItem = false
        /// What the compound opened, until the server closed it.
        private var openedFileID: FileID?
        private var unansweredCount = 0
        private var failure: any Error?
        private var completion: ((any Error?) -> Void)?

        /// Starts a compound about something open on the server or, by default, about an item that it opens first, with
        /// ``open(_:)``.
        init(context: Context, operation: String, fileID: FileID = .allOnes) {
            self.context = context
            self.operation = operation
            self.fileID = fileID
        }

        /// Starts a compound about an open file.
        convenience init(context: Context, operation: String, file: FileHandle) throws {
            try self.init(
                context: context,
                operation: operation,
                fileID: FileID(Bridge.fileID(of: file, context: context))
            )
        }

        /// Starts a compound that opens an item.
        convenience init(context: Context, operation: String, opening open: OpenRequest) throws {
            self.init(context: context, operation: operation)
            _ = try self.open(open)
        }

        deinit {
            if let head {
                smb2_free_pdu(context.raw, head)
            }
            inputs.forEach { $0.deallocate() }
        }

        // MARK: Requests

        /// Opens an item, which every other request of the compound acts on. Must be the first request.
        ///
        /// On a context that reads a snapshot, the item is the one of then.
        func open(_ open: OpenRequest) throws -> Answer<OpenReply> {
            if !open.isReadOnly {
                try context.requireWritable(operation: operation)
            }
            var request = smb2_create_request()
            request.requested_oplock_level = open.opLockLevel.rawValue
            request.impersonation_level = UInt32(SMB2_IMPERSONATION_IMPERSONATION)
            request.desired_access = open.access.rawValue
            request.share_access = open.sharing.rawValue
            request.create_disposition = open.disposition.rawValue
            request.create_options = open.options.rawValue
            let timeWarp = context.snapshot.map(CreateContext.timeWarp)
            var contexts = CreateContext.encode(open.contexts + (timeWarp.map { [$0] } ?? []))
            let opened = Answer<OpenReply>(operation: operation)
            try append(opened) { callback, callbackData in
                // libsmb2 copies the contexts and encodes the path, with `\` between its components, before the command
                // is returned.
                open.path.withCString { path in
                    contexts.withUnsafeMutableBytes { contexts in
                        request.name = path
                        request.create_context = contexts.baseAddress?.assumingMemoryBound(to: UInt8.self)
                        request.create_context_length = UInt32(contexts.count)
                        return smb2_cmd_create_async(context.raw, &request, callback, callbackData)
                    }
                }
            } receive: { [unowned self, operation] status, commandData in
                guard status == .success, let commandData else {
                    if status == .stoppedOnSymlink, let commandData {
                        linkOnPath = try Self.linkOnPath(
                            commandData.assumingMemoryBound(to: smb2_error_reply.self).pointee,
                            operation: operation
                        )
                    }
                    throw SMBError.fromStatus(status, operation: operation)
                }
                let reply = commandData.assumingMemoryBound(to: smb2_create_reply.self).pointee
                openedFileID = FileID(reply.file_id)
                // libsmb2 checked that the contexts are inside the reply.
                let contexts = UnsafeRawBufferPointer(
                    start: reply.create_context,
                    count: reply.create_context == nil ? 0 : Int(reply.create_context_length)
                )
                return try OpenReply(
                    fileID: FileID(reply.file_id),
                    version: FileVersion(
                        size: reply.end_of_file,
                        creationTime: FileTime(rawValue: reply.creation_time),
                        modificationTime: FileTime(rawValue: reply.last_write_time),
                        changeTime: FileTime(rawValue: reply.change_time)
                    ),
                    contexts: CreateContext.decode(ReplyReader(contexts, operation: operation))
                )
            }
            return opened
        }

        private static func linkOnPath(_ error: smb2_error_reply, operation: String) throws -> LinkOnPath {
            let data = UnsafeRawBufferPointer(
                start: error.error_data,
                count: error.error_data == nil ? 0 : Int(clamping: error.byte_count)
            )
            return try LinkOnPath(
                ReplyReader(data, operation: operation),
                isInErrorContext: error.error_context_count > 0
            )
        }

        /// Asks for an information class of the item, and has `decode` read the reply as the server sent it. The reply
        /// is empty when the server has nothing to report.
        ///
        /// libsmb2 takes a reply it cannot decode for a broken connection, and its decoders are strict where servers
        /// are not: it rejects a `FileFsAttributeInformation` of less than 20 bytes, which is what a filesystem with a
        /// name of up to three characters ("FAT", "UDF") gives. So libsmb2 is told to decode every reply as
        /// `FileStandardInformation`, which accepts any length, and `decode` gets the bytes received instead. The
        /// request is already encoded by then, so the server still gets the right class.
        ///
        /// - Parameters:
        ///   - maximumLength: The most bytes the server may answer with, up to 64 KiB.
        ///   - acceptsPartialReply: Whether a reply cut at `maximumLength` is as good as a whole one. Otherwise it is
        /// an error.
        func query<Value>(
            _ information: InformationClass,
            maximumLength: Int = 4096,
            acceptsPartialReply: Bool = false,
            isRequired: Bool = true,
            decode: @escaping (ReplyReader) throws -> Value
        ) throws -> Answer<Value> {
            var request = smb2_query_info_request()
            request.info_type = information.infoType
            request.file_info_class = information.infoClass
            request.additional_information = information.additionalInformation
            request.output_buffer_length = UInt32(maximumLength)
            request.file_id = fileID.raw
            let answer = Answer<Value>(operation: operation)
            try append(answer, isRequired: isRequired) { callback, callbackData in
                let pdu = smb2_cmd_query_info_async(context.raw, &request, callback, callbackData)
                pdu?.pointee.info_type = UInt8(SMB2_0_INFO_FILE)
                pdu?.pointee.file_info_class = UInt8(SMB2_FILE_STANDARD_INFORMATION)
                return pdu
            } receive: { [context, operation] status, commandData in
                let isPartial = status == .bufferOverflow
                guard status == .success || isPartial, let commandData else {
                    throw SMBError.fromStatus(status, operation: operation)
                }
                let reply = commandData.assumingMemoryBound(to: smb2_query_info_reply.self).pointee
                if let decoded = reply.output_buffer {
                    smb2_free_data(context.raw, decoded)
                }
                guard !isPartial || acceptsPartialReply else {
                    throw SMBError.fromStatus(status, operation: operation)
                }
                return try context.withReceivedOutputBuffer(
                    offset: Int(reply.output_buffer_offset),
                    count: Int(clamping: reply.output_buffer_length),
                    replySize: SMB2_QUERY_INFO_REPLY_SIZE
                ) { try decode(ReplyReader($0, operation: operation, isPartial: isPartial)) }
            }
            return answer
        }

        /// Asks for the next entries of a directory.
        ///
        /// - Parameters:
        ///   - pattern: What their names must match, with `*` for any characters and `?` for one. The server keeps to
        /// the one it was given first.
        ///   - maximumLength: The most bytes the server may answer with. See
        /// ``Bridge/Context/maximumQueryLength(count:credits:)``.
        func queryDirectory(
            matching pattern: String,
            maximumLength: Int,
            isRequired: Bool = true
        ) throws -> Answer<DirectoryPage> {
            var request = smb2_query_directory_request()
            request.file_information_class = UInt8(SMB2_FILE_ID_FULL_DIRECTORY_INFORMATION)
            request.output_buffer_length = UInt32(maximumLength)
            request.file_id = fileID.raw
            let answer = Answer<DirectoryPage>(operation: operation)
            try append(answer, isRequired: isRequired) { callback, callbackData in
                pattern.withCString { pattern in
                    request.name = pattern
                    return smb2_cmd_query_directory_async(context.raw, &request, callback, callbackData)
                }
            } receive: { [operation] status, commandData in
                // The first answer is the other one when no name matches.
                guard status != .noMoreFiles, status != .noSuchFile else { return .end }
                guard status == .success, let commandData else {
                    throw SMBError.fromStatus(status, operation: operation)
                }
                let reply = commandData.assumingMemoryBound(to: smb2_query_directory_reply.self).pointee
                let page = UnsafeRawBufferPointer(
                    start: reply.output_buffer,
                    count: reply.output_buffer == nil ? 0 : Int(clamping: reply.output_buffer_length)
                )
                let entries = try DirectoryEntry.decode(ReplyReader(page, operation: operation))
                return entries.isEmpty ? .end : .entries(entries)
            }
            return answer
        }

        /// Memory that a read fills.
        private final class ReadBuffer {
            let bytes: UnsafeMutablePointer<UInt8>

            init(count: Int) {
                bytes = .allocate(capacity: count)
            }

            deinit {
                bytes.deallocate()
            }
        }

        /// Reads bytes of the file. The answer is shorter than `count` at the end of the file, and empty past it.
        ///
        /// - Parameters:
        ///   - offset: Where in the file the bytes start.
        ///   - count: How many bytes to read, no more than ``Bridge/Context/maximumReadLength(reserving:)``.
        func read(at offset: FileOffset, count: Int, isRequired: Bool = true) throws -> Answer<Data> {
            let buffer = ReadBuffer(count: count)
            var request = smb2_read_request()
            request.file_id = fileID.raw
            request.offset = offset
            request.length = UInt32(count)
            request.buf = buffer.bytes
            let answer = Answer<Data>(operation: operation)
            try append(answer, isRequired: isRequired) { callback, callbackData in
                smb2_cmd_read_async(context.raw, &request, callback, callbackData)
            } receive: { [operation] status, commandData in
                guard status != .endOfFile else { return Data() }
                guard status == .success, let commandData else {
                    throw SMBError.fromStatus(status, operation: operation)
                }
                let reply = commandData.assumingMemoryBound(to: smb2_read_reply.self).pointee
                let length = Int(clamping: reply.data_length)
                guard length <= count else {
                    throw SMBError.unknown(
                        operation: operation,
                        message: "Server returned more bytes than requested"
                    )
                }
                return Data(bytes: buffer.bytes, count: length)
            }
            return answer
        }

        /// Sets an information class of the item to `data`, encoded as the server takes it.
        func set(_ information: InformationClass, to data: Data) throws {
            var request = smb2_set_info_request()
            request.info_type = information.infoType
            request.file_info_class = information.infoClass
            request.additional_information = information.additionalInformation
            request.buffer_length = UInt32(data.count)
            request.file_id = fileID.raw
            try append(Answer<Void>(operation: operation)) { callback, callbackData in
                // In passthrough mode libsmb2 copies the data as it is, instead of encoding a C structure of its own.
                // Only the encoding of this request sees the mode.
                smb2_set_passthrough(context.raw, 1)
                defer { smb2_set_passthrough(context.raw, 0) }
                var data = data
                return data.withUnsafeMutableBytes { buffer in
                    request.input_data = buffer.baseAddress
                    return smb2_cmd_set_info_async(context.raw, &request, callback, callbackData)
                }
            } receive: { [operation] status, _ in
                guard status == .success else { throw SMBError.fromStatus(status, operation: operation) }
            }
        }

        /// Sends a control code with `input`, and has `decode` read what the server answers, as it was received.
        ///
        /// - Parameters:
        ///   - maximumLength: The most bytes the server may answer with, at least one. See
        /// ``Bridge/Context/maximumQueryLength(count:credits:)`` for more than 64 KiB.
        ///   - acceptsPartialReply: Whether a reply cut at `maximumLength` is worth reading. Otherwise it is an error.
        func control<Value>(
            _ code: ControlCode,
            input: Data = Data(),
            maximumLength: Int = 4096,
            acceptsPartialReply: Bool = false,
            decode: @escaping (ReplyReader) throws -> Value
        ) throws -> Answer<Value> {
            var request = smb2_ioctl_request()
            request.ctl_code = code.rawValue
            request.file_id = fileID.raw
            request.max_output_response = UInt32(maximumLength)
            request.flags = UInt32(SMB2_0_IOCTL_IS_FSCTL)
            if !input.isEmpty {
                let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: input.count, alignment: 1)
                buffer.copyBytes(from: input)
                inputs.append(buffer)
                request.input = buffer.baseAddress
                request.input_count = UInt32(input.count)
            }
            let answer = Answer<Value>(operation: operation)
            try append(answer) { callback, callbackData in
                let pdu = smb2_cmd_ioctl_async(context.raw, &request, callback, callbackData)
                if maximumLength > 65536 {
                    // libsmb2 takes one credit for every control code (MS-SMB2 3.1.5.2).
                    pdu?.pointee.header.credit_charge = UInt16(clamping: (maximumLength - 1) / 65536 + 1)
                }
                return pdu
            } receive: { [context, operation] status, commandData in
                let isPartial = status == .bufferOverflow
                guard status == .success || isPartial, let commandData else {
                    throw SMBError.fromStatus(status, operation: operation)
                }
                let reply = commandData.assumingMemoryBound(to: smb2_ioctl_reply.self).pointee
                // libsmb2 made a copy, decoded for some codes, and leaves it to the caller to free.
                if let output = reply.output {
                    smb2_free_data(context.raw, output)
                }
                guard !isPartial || acceptsPartialReply else {
                    throw SMBError.fromStatus(status, operation: operation)
                }
                return try context.withReceivedOutputBuffer(
                    offset: Int(clamping: reply.output_offset),
                    count: Int(clamping: reply.output_count),
                    replySize: SMB2_IOCTL_REPLY_SIZE
                ) { try decode(ReplyReader($0, operation: operation, isPartial: isPartial)) }
            }
            return answer
        }

        /// Closes the item. A failed close takes nothing from what the requests before it answered, so it is no error.
        ///
        /// A server may fail a request of a compound with the error of the one before it (MS-SMB2 3.3.5.2.7.2), and a
        /// read at the end of a file is an error too. If that keeps the item open, the compound closes it with a
        /// request of its own before it finishes.
        ///
        /// - Parameter isRequired: Whether a failed close is an error after all, for one that does something else too.
        func close(isRequired: Bool = false) throws {
            closesItem = true
            try appendClose(of: fileID, isRequired: isRequired)
        }

        private func appendClose(of fileID: FileID, isRequired: Bool = false) throws {
            var request = smb2_close_request(flags: 0, file_id: fileID.raw)
            try append(Answer<Void>(operation: operation), isRequired: isRequired) { callback, callbackData in
                smb2_cmd_close_async(context.raw, &request, callback, callbackData)
            } receive: { [unowned self, operation] status, _ in
                // The last two come from libsmb2, about a connection that does not answer.
                if [.success, .cancelled, .ioTimeout].contains(status) {
                    openedFileID = nil
                }
                guard status == .success else { throw SMBError.fromStatus(status, operation: operation) }
            }
        }

        /// Adds the request that `command` creates. `receive` turns its reply into `answer`.
        private func append<Value>(
            _ answer: Answer<Value>,
            isRequired: Bool = true,
            creating command: (smb2_command_cb, UnsafeMutableRawPointer) -> UnsafeMutablePointer<smb2_pdu>?,
            receive: @escaping (SMBStatus, UnsafeMutableRawPointer?) throws -> Value
        ) throws {
            let request = Request(compound: self) { status, commandData in
                let result = Result { try receive(status, commandData) }
                answer.result = result
                if isRequired {
                    _ = try result.get()
                }
            }
            guard let pdu = command(Self.callback, Unmanaged.passUnretained(request).toOpaque()) else {
                throw SMBError.fromBridge(context, operation: operation)
            }
            requests.append(request)
            if let head {
                smb2_add_compound_pdu(context.raw, head, pdu)
            }
            else {
                head = pdu
            }
        }

        // MARK: Sending

        /// Queues the compound. `completion` runs on the context queue after the last reply, with the error the
        /// compound failed with, or `nil`.
        ///
        /// libsmb2 calls the callback of every request exactly once, also when it expires or the context is destroyed,
        /// so `completion` always runs. The compound keeps itself alive until then.
        func send(completion: @escaping (any Error?) -> Void) {
            guard head != nil else { return }
            self.completion = completion
            _ = Unmanaged.passRetained(self)
            if !queueRequests() {
                finish(SMBError.fromBridge(context, operation: operation))
            }
        }

        /// Hands the requests added since the last time to libsmb2. Returns `false` if it refused them, in which case
        /// it calls no callback.
        private func queueRequests() -> Bool {
            guard let head else { return false }
            self.head = nil
            unansweredCount = requests.count
            smb2_queue_pdu(context.raw, head)
            return context.raw.pointee.queue_rejected == 0
        }

        private func finish(_ error: any Error?) {
            let completion = completion
            self.completion = nil
            completion?(error)
            // Balances `send(completion:)`. Nothing may touch `self` after this.
            Unmanaged.passUnretained(self).release()
        }

        private final class RunState: PendingOperationState {
            var status: Int32 = SMB2_STATUS_SUCCESS
            var isFinished = false
            var error: any Error?
        }

        /// Sends the compound and waits for its replies. Must run alone on the context queue.
        func run() throws {
            let state = RunState()
            send { error in
                state.error = error
                state.isFinished = true
            }
            try serviceUntilFinished(context: context, state: state)
            if let error = state.error {
                throw error
            }
        }

        private static let callback: smb2_command_cb = { _, status, commandData, callbackData in
            guard let callbackData else { return }
            let request = Unmanaged<Request>.fromOpaque(callbackData).takeUnretainedValue()
            request.compound.didAnswer(
                request,
                status: SMBStatus(rawValue: UInt32(bitPattern: status)),
                commandData: commandData
            )
        }

        private func didAnswer(_ request: Request, status: SMBStatus, commandData: UnsafeMutableRawPointer?) {
            do {
                try request.receive(status, commandData)
            }
            catch {
                failure = failure ?? error
            }
            if status == .shutdown {
                // The context is being destroyed, and takes no more requests.
                openedFileID = nil
            }
            unansweredCount -= 1
            guard unansweredCount == 0 else { return }
            // A compound that fails hands nobody what it opened.
            if let openedFileID, closesItem || failure != nil {
                self.openedFileID = nil
                // The answered requests stay until the compound is gone: libsmb2 is still in the callback of the last.
                answered += requests
                requests = []
                if (try? appendClose(of: openedFileID)) != nil, queueRequests() {
                    return
                }
            }
            finish(failure)
        }
    }

    /// Sends a compound that changes nothing on the server, so it overlaps the requests around it.
    ///
    /// - Parameters:
    ///   - requestCount: The requests of the compound, which decide its credits, with `byteCount`.
    ///   - byteCount: The most bytes the compound reads.
    ///   - build: Makes the compound, on the context queue, and the closure that gives the answer once all its replies
    /// have arrived.
    static func ask<Value: Sendable>(
        context: Context,
        requestCount: Int,
        byteCount: Int = 0,
        build: @escaping @Sendable (Context) throws -> (compound: Compound, answer: () throws -> Value)
    ) async throws -> Value {
        try await performOverlapped(
            context: context,
            byteCount: byteCount,
            pduCount: requestCount,
            isWithdrawable: false
        ) { context, call in
            let (compound, answer) = try build(context)
            compound.send { error in
                call.resolve(Result {
                    if let error {
                        throw error
                    }
                    return try answer()
                })
            }
        }
    }
}
