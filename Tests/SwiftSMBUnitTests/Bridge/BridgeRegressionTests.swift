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
        let pointer = UnsafeMutablePointer<smb2dir>.allocate(capacity: 1)
        defer { pointer.deallocate() }
        let directory = Bridge.DirectoryHandle(raw: pointer)
        _ = try await Bridge.perform(context: context) { directory.takeRaw() != nil }

        await #expect(throws: SMBMisuseError.directoryUsedAfterClosing) {
            try await Bridge.readDir(context: context, directory: directory)
        }
        await #expect(throws: SMBMisuseError.directoryUsedAfterClosing) {
            try await Bridge.rewindDir(context: context, directory: directory)
        }
        await #expect(throws: SMBMisuseError.directoryUsedAfterClosing) {
            try await Bridge.tellDir(context: context, directory: directory)
        }
        await #expect(throws: SMBMisuseError.directoryUsedAfterClosing) {
            try await Bridge.seekDir(context: context, directory: directory, location: 0)
        }
        try await Bridge.closeDir(context: context, directory: directory)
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

    @Test("basic information timestamps handle the Unix epoch and invalid dates")
    func basicInformationTimestamps() throws {
        var epoch = try Bridge.BasicInfoTime(date: Date(timeIntervalSince1970: 0)).timeval
        #expect(epoch.tv_sec != 0 || epoch.tv_usec != 0)
        #expect(smb2_timeval_to_win(&epoch) == 116_444_736_000_000_000)

        let omitted = try Bridge.BasicInfoTime(date: nil).timeval
        #expect(omitted.tv_sec == 0xFFFF_FFFF)
        #expect(UInt32(truncatingIfNeeded: omitted.tv_usec) == UInt32.max)
        for interval in [Double.nan, .infinity, -.infinity, Double.greatestFiniteMagnitude, -11_644_473_601] {
            #expect(throws: SMBError.self) {
                try Bridge.BasicInfoTime(date: Date(timeIntervalSince1970: interval))
            }
        }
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
                operation: "smb2_open_async_with_oplock_or_lease",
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
