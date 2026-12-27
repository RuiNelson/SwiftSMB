@testable import SwiftSMB
import Testing

struct OpenFlagsTests {
    @Test("open flags map to the bridge's access mode and options")
    func openFlagsMapToBridge() {
        #expect(SMBOpenFlags.read.bridgeValue == Bridge.OpenFlags(.readOnly))
        #expect(SMBOpenFlags.write.bridgeValue == Bridge.OpenFlags(.writeOnly))
        #expect(SMBOpenFlags([.read, .write]).bridgeValue == Bridge.OpenFlags(.readWrite))
        #expect(
            SMBOpenFlags([.write, .append, .create, .truncate, .exclusive, .synchronous]).bridgeValue
                == Bridge.OpenFlags(.writeOnly, options: [.append, .create, .truncate, .exclusive, .synchronous])
        )
        #expect(SMBOpenFlags([]).bridgeValue == nil)
        #expect(SMBOpenFlags([.create, .append]).bridgeValue == nil)
    }
}
