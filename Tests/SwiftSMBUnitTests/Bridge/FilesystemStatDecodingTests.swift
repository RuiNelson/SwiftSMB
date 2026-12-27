@testable import SwiftSMB
import Testing

/// Decoding of the filesystem information replies (MS-FSCC 2.5), and what ``SMBFilesystemStat`` makes of them.
struct FilesystemStatDecodingTests {
    private static func bytes(_ value: some FixedWidthInteger) -> [UInt8] {
        withUnsafeBytes(of: value.littleEndian) { Array($0) }
    }

    private static func utf16(_ string: String) -> [UInt8] {
        string.utf16.flatMap { bytes($0) }
    }

    private static func fullSize(
        blocks: UInt64 = 100,
        available: UInt64 = 5,
        free: UInt64 = 10,
        sectors: UInt32 = 8,
        sectorSize: UInt32 = 512
    ) -> [UInt8] {
        bytes(blocks) + bytes(available) + bytes(free) + bytes(sectors) + bytes(sectorSize)
    }

    private static func attribute(name: String, nameLength: UInt32? = nil, maximum: UInt32 = 255) -> [UInt8] {
        let name = utf16(name)
        return bytes(UInt32(0x0001_006F)) + bytes(maximum) + bytes(nameLength ?? UInt32(name.count)) + name
    }

    private static func volume(label: String, labelLength: UInt32? = nil) -> [UInt8] {
        let label = utf16(label)
        return bytes(UInt64(0)) + bytes(UInt32(0x0998_BFE7)) + bytes(labelLength ?? UInt32(label.count)) + [0, 0] +
            label
    }

    private static func size(_ bytes: [UInt8]) -> Bridge.FilesystemSize? {
        bytes.withUnsafeBytes { Bridge.FilesystemSize($0) }
    }

    private static func attributes(_ bytes: [UInt8]) -> Bridge.FilesystemAttributeInformation? {
        bytes.withUnsafeBytes { Bridge.FilesystemAttributeInformation($0) }
    }

    private static func volumeInformation(_ bytes: [UInt8]) -> Bridge.FilesystemVolumeInformation? {
        bytes.withUnsafeBytes { Bridge.FilesystemVolumeInformation($0) }
    }

    @Test("every reported value reaches the public type") func publicValues() throws {
        let stat = try SMBFilesystemStat(Bridge.VFSStat(
            size: #require(Self.size(Self.fullSize())),
            attributes: Self.attributes(Self.attribute(name: "NTFS")),
            volume: Self.volumeInformation(Self.volume(label: "Documentação"))
        ))
        #expect(stat.blockSize == 4096)
        #expect(stat.fragmentSize == 4096)
        #expect(stat.blocks == 100)
        #expect(stat.freeBlocks == 10)
        #expect(stat.availableBlocks == 5)
        #expect(stat.filesystemID == 0x0998_BFE7)
        #expect(stat.maximumNameLength == 255)
        #expect(stat.volumeName == "Documentação")
        #expect(stat.filesystemName == "NTFS")
        #expect(stat.flags.rawValue == 0x0001_006F)
        #expect(stat.flags.isSuperset(of: [.persistentACLs, .sparseFiles, .volumeQuotas, .objectIDs]))
        #expect(!stat.flags.contains(.readOnlyVolume))
        #expect((stat.fileCount, stat.freeFileCount, stat.availableFileCount) == (0, 0, 0))
    }

    @Test("refused optional queries leave their values unknown") func refusedOptionalQueries() throws {
        let stat = try SMBFilesystemStat(Bridge.VFSStat(
            size: #require(Self.size(Self.fullSize())),
            attributes: nil,
            volume: nil
        ))
        #expect(stat.totalBytes == 409_600)
        #expect(stat.filesystemID == 0)
        #expect(stat.maximumNameLength == 0)
        #expect(stat.flags.isEmpty)
        #expect(stat.volumeName == nil)
        #expect(stat.filesystemName == nil)
    }

    @Test("filesystem names of any length are read", arguments: ["", "X", "FAT", "UDF", "ext4", "exFAT"])
    func shortFilesystemNames(name: String) throws {
        let information = try #require(Self.attributes(Self.attribute(name: name)))
        #expect(information.filesystemName == (name.isEmpty ? nil : name))
        #expect(information.maximumNameLength == 255)
    }

    @Test("lengths past the end of the reply are cut, never read") func excessiveLengths() throws {
        #expect(Self.attributes(Self.attribute(name: "NTFS", nameLength: .max))?.filesystemName == "NTFS")
        #expect(Self.volumeInformation(Self.volume(label: "Data", labelLength: .max))?.volumeName == "Data")
        #expect(Self.volumeInformation(Self.volume(label: "", labelLength: 8))?.volumeName == nil)
        // An odd length leaves half a code unit out.
        #expect(Self.attributes(Self.attribute(name: "NTFS", nameLength: 5))?.filesystemName == "NT")
    }

    @Test("a terminator ends a name") func terminatedName() {
        #expect(Self.attributes(Self.attribute(name: "NTFS\0"))?.filesystemName == "NTFS")
        #expect(Self.volumeInformation(Self.volume(label: "\0"))?.volumeName == nil)
    }

    @Test("a negative maximum name length is unknown") func negativeNameLength() {
        #expect(Self.attributes(Self.attribute(name: "NTFS", maximum: .max))?.maximumNameLength == 0)
    }

    @Test("incomplete replies are refused") func incompleteReplies() {
        for count in 0 ..< 32 {
            #expect(Self.size(Array(Self.fullSize().prefix(count))) == nil)
        }
        for count in 0 ..< 12 {
            #expect(Self.attributes(Array(Self.attribute(name: "NTFS").prefix(count))) == nil)
        }
        for count in 0 ..< 18 {
            #expect(Self.volumeInformation(Array(Self.volume(label: "Data").prefix(count))) == nil)
        }
    }

    @Test("extreme sizes neither trap nor wrap") func extremeSizes() throws {
        let largest = try #require(Self.size(Self.fullSize(
            blocks: .max,
            available: .max,
            free: .max,
            sectors: .max,
            sectorSize: .max
        )))
        #expect(largest.blockSize == 0xFFFF_FFFE_0000_0001)
        let stat = SMBFilesystemStat(Bridge.VFSStat(size: largest, attributes: nil, volume: nil))
        #expect(stat.totalBytes == .max)
        #expect(stat.freeBytes == .max)
        #expect(stat.availableBytes == .max)

        let empty = try #require(Self.size(Self.fullSize(sectors: 0)))
        #expect(SMBFilesystemStat(Bridge.VFSStat(size: empty, attributes: nil, volume: nil)).totalBytes == 0)
    }
}
