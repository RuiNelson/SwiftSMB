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

// A cache holds up to 256 MiB in memory by default. Attach it, and nothing else in your code changes.
let cache = SMBReferenceCache(configuration: .init())
connection.attachCache(cache)

for attempt in 1 ... 2 {
    let elapsed = try await clock.measure {
        _ = try await connection.loadFile(path: "Tutorial/cache-demo.bin")
    }
    print("Read \(attempt) with a cache: \(elapsed)")
}
