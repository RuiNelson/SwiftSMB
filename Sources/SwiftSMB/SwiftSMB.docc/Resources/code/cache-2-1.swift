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

for attempt in 1 ... 2 {
    let elapsed = try await clock.measure {
        _ = try await connection.loadFile(at: "Tutorial/cache-demo.bin")
    }
    print("Read \(attempt) without a cache: \(elapsed)")
}

// A cache holds up to 256 MiB in memory by default. Attach it, and nothing else in your code changes.
let cache = SMB.ReferenceCache(configuration: .init())
connection.attachCache(cache)

for attempt in 1 ... 2 {
    let elapsed = try await clock.measure {
        _ = try await connection.loadFile(at: "Tutorial/cache-demo.bin")
    }
    print("Read \(attempt) with a cache: \(elapsed)")
}
