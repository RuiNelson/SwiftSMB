#if canImport(EXIFKit)
    import Foundation
    import SwiftSMB
    import SwiftSMBEXIFKit
    import Testing

    @Suite(.tags(.integration), .serverConcurrencyLimit)
    struct CookbookImageMetadataTests {
        @Test("read, edit and remove metadata by path compiles and runs")
        func byPath() async throws {
            try await withCookbookPhoto { connection, photo, shared in
                let metadata = try await connection.imageMetadata(path: photo)
                print(metadata.make as Any, metadata.model as Any, metadata.dateTimeOriginal as Any)
                if let thumbnail = try await metadata.readThumbnail() {
                    #expect(!thumbnail.isEmpty)
                }

                var edited = try await connection.imageMetadata(path: photo)
                edited.ifd0.set(tagID: Tag.artist, value: .ascii("Anna"))
                try await connection.writeImageMetadata(edited, path: photo)
                try await connection.writeImageMetadata(edited, path: photo, to: shared)
                try await connection.removeImageMetadata(path: photo, to: shared)

                let tuned = try await connection.imageMetadata(
                    path: photo,
                    options: ReadOptions(readAheadBytes: 256 * 1024)
                )
                #expect(tuned.artist == "Anna")
                #expect(try await connection.loadFile(path: shared).range(of: Data("Anna".utf8)) == nil)
            }
        }

        @Test("edit through file handles compiles and runs")
        func withHandles() async throws {
            try await withCookbookPhoto { connection, photo, shared in
                do {
                    let source = try await connection.openFile([.read], path: photo)
                    defer { try? await source.close() }

                    var metadata = try await source.imageMetadata()
                    metadata.ifd0.set(tagID: Tag.artist, value: .ascii("Anna"))

                    let destination = try await connection.openFile([.read, .write, .create, .truncate], path: shared)
                    defer { try? await destination.close() }

                    try await source.writeImageMetadata(metadata, to: destination)
                }
                #expect(try await connection.imageMetadata(path: shared).artist == "Anna")
            }
        }
    }

    /// Runs `body` with a photo and a destination path for its edited copy, in a directory removed afterwards.
    private func withCookbookPhoto(_ body: (SMBClient, String, String) async throws -> Void) async throws {
        let connection = try await cookbookConnection()
        defer { try? await connection.close() }

        let directory = uniquePath("cookbook-exif")
        try await connection.createDirectory(path: directory)
        do {
            let photo = "\(directory)/IMG_0001.JPG"
            try await connection.dumpToFile(makeJPEG(make: "SwiftSMB"), path: photo)
            try await body(connection, photo, "\(directory)/shared.jpg")
        }
        catch {
            try? await connection.delete(path: directory)
            throw error
        }
        try await connection.delete(path: directory)
    }
#endif
