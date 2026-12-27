#if canImport(EXIFKit)
    import Foundation
    import SwiftSMB
    import SwiftSMBEXIFKit
    import Testing

    @Suite("Cache: EXIFKit edits", .tags(.integration), .serverConcurrencyLimit, .serialized)
    struct EXIFKitCacheTests {
        @Test("an in-place edit reads through the cache and reports its temporary file and renames")
        func inPlaceEdit() async throws {
            try await withCacheTestDirectory { connection, directory in
                let path = "\(directory)/image.jpg"
                try await connection.dumpToFile(makeJPEG(make: "SwiftSMB"), path: path)
                let cache = RecordingCache()
                connection.attachCache(cache)

                var metadata = try await connection.imageMetadata(path: path)
                metadata.ifd0.set(tagID: Tag.artist, value: .ascii("Photographer"))
                try await connection.writeImageMetadata(metadata, path: path)

                connection.detachCache()
                let edited = try await connection.imageMetadata(path: path)
                let events = await cache.events

                #expect(edited.artist == "Photographer")
                #expect(events.contains(.retrieveBlock(path: path, offset: 0, upTo: 128 * 1024)))

                // The image moves to a backup, the temporary file takes its place, and the backup is removed.
                let renames = events.compactMap { event -> (from: String, to: String)? in
                    switch event {
                    case let .didRename(from, to):
                        (from, to)
                    default:
                        nil
                    }
                }
                #expect(renames.count == 2)
                let backup = try #require(renames.first?.to)
                let temporary = try #require(renames.last?.from)
                #expect(renames.first?.from == path)
                #expect(renames.last?.to == path)
                #expect(events.contains(.invalidate(path: temporary)))
                #expect(events.contains { event in
                    switch event {
                    case let .storeBlock(written, _, _, source):
                        written == temporary && source == .upload
                    default:
                        false
                    }
                })
                #expect(events.last == .invalidate(path: backup))
                #expect(await cache.requestContractViolations() == [])
            }
        }
    }
#endif
