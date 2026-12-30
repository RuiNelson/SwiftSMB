@testable import SwiftSMB
import Foundation
import SMB2
import Testing

struct BridgeRegressionTests {
    @Test("captured file handles reject every operation after close")
    func capturedFileHandleRejectsOperationsAfterClose() async throws {
        let context = try Bridge.createContext()
        defer { await Bridge.destroyContext(context: context) }
        // A stale pointer must never reach C. Removing it on the queue models a close that ran after a caller captured
        // the wrapper but before that caller's operation was enqueued.
        let file = Bridge.FileHandle(raw: OpaquePointer(bitPattern: 1)!)
        _ = try await Bridge.perform(context: context) { file.takeRaw() != nil }

        await #expect(throws: SMBMisuseError.fileUsedAfterClosing) {
            try await Bridge.read(context: context, file: file, count: 1)
        }
        await #expect(throws: SMBMisuseError.fileUsedAfterClosing) {
            try await Bridge.read(context: context, file: file, count: 1, offset: 0)
        }
        await #expect(throws: SMBMisuseError.fileUsedAfterClosing) {
            try await Bridge.write(context: context, file: file, data: Data([1]))
        }
        await #expect(throws: SMBMisuseError.fileUsedAfterClosing) {
            try await Bridge.write(context: context, file: file, data: Data([1]), offset: 0)
        }
        await #expect(throws: SMBMisuseError.fileUsedAfterClosing) {
            try await Bridge.seek(context: context, file: file, offset: 0, whence: SEEK_SET)
        }
        await #expect(throws: SMBMisuseError.fileUsedAfterClosing) {
            try await Bridge.sync(context: context, file: file)
        }
        await #expect(throws: SMBMisuseError.fileUsedAfterClosing) {
            try await Bridge.fileStatistics(context: context, file: file)
        }
        await #expect(throws: SMBMisuseError.fileUsedAfterClosing) {
            try await Bridge.truncate(context: context, file: file, length: 0)
        }
        await #expect(throws: SMBMisuseError.fileUsedAfterClosing) {
            try await Bridge.lock(context: context, file: file, flags: .exclusive)
        }
        await #expect(throws: SMBMisuseError.fileUsedAfterClosing) {
            try await Bridge.notifyChange(context: context, directory: file) { _ in }
        }
        try await Bridge.close(context: context, file: file)
    }

    @Test("captured directory handles reject operations after close")
    func capturedDirectoryHandleRejectsOperationsAfterClose() async throws {
        let context = try Bridge.createContext()
        defer { await Bridge.destroyContext(context: context) }
        let directory = Bridge.DirectoryHandle(fileID: .allOnes)
        await Bridge.closeDir(context: context, directory: directory)

        await #expect(throws: SMBMisuseError.directoryUsedAfterClosing) {
            try await Bridge.readDir(context: context, directory: directory)
        }
        #expect(throws: SMBMisuseError.directoryUsedAfterClosing) { try directory.withState { $0.position } }
        await #expect(throws: SMBMisuseError.directoryUsedAfterClosing) {
            try await Bridge.seekDir(context: context, directory: directory, location: 0)
        }
        await Bridge.closeDir(context: context, directory: directory)
    }

    @Test("seek arithmetic rejects positions past the signed offset of libsmb2")
    func seekRejectsOverflow() throws {
        let last = FileOffset(Int64.max)
        #expect(try Bridge.seekDestination(from: 10, offset: 0) == 10)
        #expect(try Bridge.seekDestination(from: 10, offset: 5) == 15)
        #expect(try Bridge.seekDestination(from: last - 1, offset: 1) == last)
        #expect(throws: SMBError.self) { try Bridge.seekDestination(from: last, offset: 1) }
        #expect(throws: SMBError.self) { try Bridge.seekDestination(from: 0, offset: last + 1) }
        #expect(throws: SMBError.self) { try Bridge.seekDestination(from: .max, offset: 1) }
    }

    @Test("oversized ACL wire lengths are rejected before queuing a request")
    func oversizedACLRejected() async throws {
        let context = try Bridge.createContext()
        defer { await Bridge.destroyContext(context: context) }
        let entry = Bridge.AccessControlEntry(
            kind: 0,
            flags: 0,
            accessMask: 1,
            trustee: Bridge.SecurityIdentifier(revision: 1, identifierAuthority: 1, subauthorities: [])
        )
        let descriptor = Bridge.SecurityDescriptor(
            owner: nil,
            group: nil,
            discretionaryAccessControlList: Bridge.AccessControlList(
                revision: 2,
                entries: Array(repeating: entry, count: 4096)
            )
        )
        await #expect(throws: SMBError.posix(
            code: POSIXErrorCode.EINVAL.rawValue,
            operation: "SMBClient.setSecurityDescriptor",
            message: "Access-control list exceeds the maximum SMB wire size"
        )) {
            try await Bridge.setSecurityDescriptor(context: context, path: "unused", descriptor: descriptor)
        }
    }

    @Test("invalid lease key lengths are rejected before C reads their bytes")
    func invalidLeaseKeyLengthsRejected() async throws {
        let context = try Bridge.createContext()
        defer { await Bridge.destroyContext(context: context) }
        for count in [0, 1, 15, 17] {
            await #expect(throws: SMBError.posix(
                code: POSIXErrorCode.EINVAL.rawValue,
                operation: "openFile",
                message: "Lease key must contain exactly 16 bytes"
            )) {
                try await Bridge.open(
                    context: context,
                    path: "unused",
                    opLockLevel: .lease,
                    leaseState: .readCaching,
                    leaseKey: Data(repeating: 0, count: count)
                )
            }
        }
    }
}
