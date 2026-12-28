import SwiftSMB
import Testing

struct SMBURLTests {
    @Test("percent escapes are decoded")
    func decodesEscapes() throws {
        let url = try SMBURL("smb://My%20Domain;jo%40home@server/My%20Share/Ol%C3%A1/100%25.txt")
        #expect(url.location == SMBLocation(host: "server", domain: "My Domain"))
        #expect(url.user == "jo@home")
        #expect(url.share == "My Share")
        #expect(url.path == "Ol\u{E1}/100%.txt")
    }

    @Test("a percent sign that starts no escape stays")
    func keepsPlainPercentSigns() throws {
        #expect(try SMBURL("smb://server/share/100% sure.txt").path == "100% sure.txt")
    }

    @Test("a password is not taken for a part of the user")
    func leavesPasswordOut() throws {
        #expect(try SMBURL("smb://bob:secret@server/share").user == "bob")
        #expect(try SMBURL("smb://a%3Ab:secret@server/share").user == "a:b")
    }

    @Test("what an escape hides is still checked", arguments: [
        "smb://server/share%00/file",
        "smb://server/share/file%00",
        "smb://us%00er@server/share",
        "smb://server/sh%2Fare/file",
        "smb://server/share/..%2F..%2Ffile",
        "smb://server/share/a%3Ab",
    ])
    func validatesDecodedComponents(url: String) {
        #expect(throws: SMBError.self) { try SMBURL(url) }
    }
}
