@testable import SwiftSMB
import Testing

struct OpenFlagsTests {
    @Test("open flags map to the bridge's access mode and options")
    func openFlagsMapToBridge() {
        #expect(SMBFile.OpenFlags.read.bridgeValue == Bridge.OpenFlags(.readOnly))
        #expect(SMBFile.OpenFlags.write.bridgeValue == Bridge.OpenFlags(.writeOnly))
        #expect(SMBFile.OpenFlags([.read, .write]).bridgeValue == Bridge.OpenFlags(.readWrite))
        #expect(
            SMBFile.OpenFlags([.write, .append, .create, .truncate, .exclusive, .synchronous]).bridgeValue
                == Bridge.OpenFlags(.writeOnly, options: [.append, .create, .truncate, .exclusive, .synchronous])
        )
        #expect(SMBFile.OpenFlags([]).bridgeValue == nil)
        #expect(SMBFile.OpenFlags([.create, .append]).bridgeValue == nil)
    }
}
