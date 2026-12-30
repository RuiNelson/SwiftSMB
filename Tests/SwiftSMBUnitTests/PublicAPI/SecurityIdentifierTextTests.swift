import SwiftSMB
import Testing

struct SecurityIdentifierTextTests {
    typealias SID = SMBSecurityDescriptor.SID

    @Test("a large authority has 12 hexadecimal digits")
    func largeAuthority() {
        let sid = SID(identifierAuthority: 0x1_0000_0000, subauthorities: [1])
        #expect(sid.description == "S-1-0x000100000000-1")
        #expect(SID(sid.description) == sid)
        #expect(SID(identifierAuthority: 0xFFFF_FFFF, subauthorities: []).description == "S-1-4294967295")
    }

    @Test("signs are refused", arguments: ["S-+1-5-32", "S-1-+5-32", "S-1-5-+32", "S-1-0x+5-32"])
    func signs(text: String) {
        #expect(SID(text) == nil)
    }
}
