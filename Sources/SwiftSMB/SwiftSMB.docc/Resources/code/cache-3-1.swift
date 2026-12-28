import Foundation
import SwiftSMB

let server = SMBLocation(host: "RASPBERRYPI.local")
let credentials = SMBCredentials(user: "Anna", password: "1987")
let connection = try await SMBClient(server, share: "Documents", credentials: credentials)
defer { try? await connection.close() }

// A 4 MiB file to read, so that the timings below mean something.
try await connection.createDirectory(path: "Tutorial", makePath: true)
try await connection.dumpToFile(Data(repeating: 0x2A, count: 4 * 1024 * 1024), path: "Tutorial/cache-demo.bin")

let clock = ContinuousClock()

for attempt in 1 ... 2 {
    let elapsed = try await clock.measure {
        _ = try await connection.loadFile(path: "Tutorial/cache-demo.bin")
    }
    print("Read \(attempt) without a cache: \(elapsed)")
}

// Give the cache its own storage to choose how much it may keep: 64 MiB in all, and no single file above 16 MiB.
let storage = SMBCache.InMemoryStorage(byteBudget: 64 * 1024 * 1024, maximumFileSize: 16 * 1024 * 1024)
let cache = SMBReferenceCache(storage: storage, configuration: .init())
connection.attachCache(cache)

for attempt in 1 ... 2 {
    let elapsed = try await clock.measure {
        _ = try await connection.loadFile(path: "Tutorial/cache-demo.bin")
    }
    print("Read \(attempt) with a cache: \(elapsed)")
}
