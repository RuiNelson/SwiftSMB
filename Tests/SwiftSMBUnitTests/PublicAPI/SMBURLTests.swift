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

    @Test("a percent sign that starts no escape does not keep the escapes next to it from being decoded", arguments: [
        ("My%20Files/100% sure.txt", "My Files/100% sure.txt"),
        ("100%%20sure.txt", "100% sure.txt"),
        ("%zz%C3%a1%", "%zz\u{E1}%"),
        ("%2%35", "%25"),
        ("100%2", "100%2"),
        ("%2541", "%41"),
    ])
    func decodesEscapesNextToPlainPercentSigns(path: String, decoded: String) throws {
        #expect(try SMBURL("smb://server/share/\(path)").path == decoded)
    }

    @Test("every component keeps its plain percent signs and decodes its escapes")
    func decodesEscapesNextToPlainPercentSignsInEveryComponent() throws {
        let url = try SMBURL("smb://a%%20b;c%%20d@server/e%%20f/g%%20h")
        #expect(url.location.domain == "a% b")
        #expect(url.user == "c% d")
        #expect(url.share == "e% f")
        #expect(url.path == "g% h")
    }

    @Test("escapes that are not valid UTF-8 are rejected", arguments: [
        ("smb://server/share/ok/%FF", "ok/%FF"),
        ("smb://server/share/%C3", "%C3"),
        ("smb://server/share/%C0%AF", "%C0%AF"),
        ("smb://server/sh%FFare/file", "sh%FFare"),
        ("smb://us%FFer:secret@server/share", "us%FFer"),
        ("smb://do%FFmain;user@server/share", "do%FFmain"),
    ])
    func rejectsInvalidUTF8(url: String, component: String) {
        #expect(throws: SMBError.invalidArgument(.invalidPercentEncoding(component), operation: "SMBURL.init")) {
            try SMBURL(url)
        }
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
        "smb://server/share/file%00%",
        "smb://server/share%00%/file",
        "smb://us%00er%@server/share",
        "smb://do%00main%;user@server/share",
        "smb://server/sh%2Fare%/file",
        "smb://server/share/..%2F..%2F100%file",
    ])
    func validatesDecodedComponents(url: String) {
        #expect(throws: SMBError.self) { try SMBURL(url) }
    }
}
