@testable import SwiftSMB
import Testing

struct TurnsTests {
    @Test("operations never overlap, and a failed one passes its turn on")
    func oneAtATime() async {
        let turns = Turns(label: "test")
        let running = Protected(0, label: "test.running")
        let finished = await withTaskGroup(of: Bool.self) { group in
            for index in 0 ..< 200 {
                group.addTask {
                    do {
                        return try await turns.take {
                            let isAlone = running.withLock { $0 += 1; return $0 == 1 }
                            await Task.yield()
                            running.withLock { $0 -= 1 }
                            if index % 3 == 0 {
                                throw CancellationError()
                            }
                            return isAlone
                        }
                    }
                    catch {
                        return index % 3 == 0
                    }
                }
            }
            return await group.reduce(into: 0) { $0 += $1 ? 1 : 0 }
        }
        #expect(finished == 200)
    }
}
