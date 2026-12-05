import Foundation
import SwiftSMB

let server = SMB.Server(host: "RASPBERRYPI.local")
let credentials = SMB.Credentials(user: "Anna", password: "1987")
let connection = try await SMB.connect(server: server, credentials: credentials, share: "Documents")
defer { try? await connection.disconnect() }

// A 4 MiB file to read, so that the timings below mean something.
try await connection.makeDirectory(at: "Tutorial", makePath: true)
try await connection.dumpToFile(Data(repeating: 0x2A, count: 4 * 1024 * 1024), to: "Tutorial/cache-demo.bin")

let clock = ContinuousClock()

// Another client writes to the share while this one holds the file in its cache. Connect it first,
// because connections forked while a cache is attached share the cache.
let other = try await connection.fork()
defer { try? await other.disconnect() }

// The cache may check files against the server through a connection of its own: fork it before attaching.
let control = try await connection.fork()
defer { try? await control.disconnect() }

let storage = SMB.InMemoryCacheStorage(byteBudget: 64 * 1024 * 1024, maximumFileSize: 16 * 1024 * 1024)
let cache = SMB.ReferenceCache(
    storage: storage,
    controlConnection: control,
    configuration: .init(
        trustPolicy: .statOnServer,   // Stat a file on the server before answering from the cache.
        revalidationInterval: 10,     // At most every 10 seconds per file.
        metadata: .answer(for: 5, includingMissing: false), // Answer stat and listings from the last 5 seconds.
        pathMatching: .caseInsensitive // Photos/A.jpg and photos/a.jpg are the same file on most shares.
    )
)
connection.attachCache(cache)

for attempt in 1...2 {
    let elapsed = try await clock.measure {
        _ = try await connection.loadFile(at: "Tutorial/cache-demo.bin")
    }
    print("Read \(attempt) with a cache: \(elapsed)")
}

// The other client rewrites the file. The cache notices, and never hands out the old bytes.
try await other.dumpToFile(Data(repeating: 0x2B, count: 4 * 1024 * 1024), to: "Tutorial/cache-demo.bin")
let changed = try await connection.loadFile(at: "Tutorial/cache-demo.bin")
print("Sees the new bytes: \(changed.first == 0x2B)")

// Detach the cache, close it once the files that use it are closed, and only then disconnect its control connection.
connection.detachCache()
await cache.close()

try await connection.removeItem(at: "Tutorial")
