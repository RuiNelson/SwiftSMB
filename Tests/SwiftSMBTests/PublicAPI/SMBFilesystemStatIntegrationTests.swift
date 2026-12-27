@testable import SwiftSMB
import Foundation
import Testing

@Suite(.tags(.integration), .serverConcurrencyLimit)
struct SMBFilesystemStatIntegrationTests {
    private static func connect(
        share: String = TestShare.private,
        configuration: SMBConfiguration = SMBConfiguration()
    ) async throws -> SMBClient {
        try await SMBClient(
            SMBLocation(host: "localhost", port: 44445),
            share: share,
            credentials: SMBCredentials(user: TestCredentials.user, password: TestCredentials.password),
            configuration: configuration
        )
    }

    private static func checkSambaValues(_ stat: SMBFilesystemStat, share: String) {
        #expect(stat.blockSize > 0)
        #expect(stat.fragmentSize == stat.blockSize)
        #expect(stat.blocks > 0)
        #expect(stat.freeBlocks > 0)
        #expect(stat.freeBlocks <= stat.blocks)
        #expect(stat.freeBlocks >= stat.availableBlocks)
        #expect(stat.maximumNameLength == 255)
        #expect(stat.filesystemID != 0)
        #expect(stat.volumeName == share)
        // Samba's default `fstype`, whatever holds the share.
        #expect(stat.filesystemName == "NTFS")
        #expect(stat.flags.isSuperset(of: [.casePreservedNames, .unicodeOnDisk]))
    }

    @Test("every value the server reports is filled in", arguments: [TestShare.private, TestShare.public])
    func reportedValues(share: String) async throws {
        let connection = try await Self.connect(share: share)
        defer { try? await connection.close() }
        try await Self.checkSambaValues(connection.filesystemStat(), share: share)
    }

    @Test("a directory and a file give the filesystem that holds them")
    func pathsBelowTheRoot() async throws {
        let connection = try await Self.connect(share: TestShare.public)
        defer { try? await connection.close() }
        let root = try await connection.filesystemStat()
        for path in [TestContent.testdirPath, TestContent.helloPath] {
            let stat = try await connection.filesystemStat(path: path)
            Self.checkSambaValues(stat, share: TestShare.public)
            #expect(stat.filesystemID == root.filesystemID)
            #expect(stat.blocks == root.blocks)
        }
    }

    @Test("a missing path throws, and the connection still works")
    func missingPath() async throws {
        let connection = try await Self.connect(share: TestShare.public)
        defer { try? await connection.close() }
        let error = await #expect(throws: SMBError.self) {
            try await connection.filesystemStat(path: uniquePath("missing"))
        }
        #expect(error?.ntStatus == .objectNameNotFound)
        try await Self.checkSambaValues(connection.filesystemStat(), share: TestShare.public)
        let stat = try await connection.stat(path: TestContent.helloPath)
        #expect(stat?.size == FileSize(TestContent.helloBytes.count))
    }

    @Test("it works sealed, signed, and on every dialect", arguments: [
        SMBConfiguration(encryption: .required),
        SMBConfiguration(signing: .required),
        SMBConfiguration(dialect: .exact(.smb2_10)),
        SMBConfiguration(dialect: .exact(.smb3_00), encryption: .required),
    ])
    func configurations(configuration: SMBConfiguration) async throws {
        let connection = try await Self.connect(configuration: configuration)
        defer { try? await connection.close() }
        try await Self.checkSambaValues(connection.filesystemStat(), share: TestShare.private)
        _ = try await connection.latency
    }

    @Test("it can run next to other requests of the connection")
    func concurrentRequests() async throws {
        let connection = try await Self.connect(share: TestShare.public)
        defer { try? await connection.close() }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0 ..< 40 {
                group.addTask {
                    if index.isMultiple(of: 2) {
                        try await Self.checkSambaValues(connection.filesystemStat(), share: TestShare.public)
                    }
                    else {
                        let stat = try await connection.stat(path: TestContent.helloPath)
                        #expect(stat?.size == FileSize(TestContent.helloBytes.count))
                    }
                }
            }
            try await group.waitForAll()
        }
    }
}
