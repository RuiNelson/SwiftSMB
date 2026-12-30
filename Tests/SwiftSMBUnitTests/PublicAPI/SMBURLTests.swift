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
        ("smb://ser%FFver:445/share", "ser%FFver:445"),
        ("smb://[fe80::1%25en%FF]/share", "[fe80::1%25en%FF]"),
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

    @Test("a server without a valid host and port is rejected", arguments: [
        ("", "smb:///share"),
        (":445", "smb://:445/share"),
        ("server:", "smb://server:/share"),
        ("server:0", "smb://server:0/share"),
        ("server:99999", "smb://server:99999/share"),
        ("server:abc", "smb://server:abc/share"),
        ("bad host", "smb://bad host/share"),
        ("b@server", "smb://a@b@server/share"),
        ("b;server", "smb://a;b;server/share"),
        ("[not-ipv6]", "smb://[not-ipv6]/share"),
        ("[fe80::1", "smb://[fe80::1/share"),
        ("[fe80::1%]", "smb://[fe80::1%]/share"),
    ])
    func rejectsInvalidServers(server: String, url: String) {
        #expect(throws: SMBError.invalidArgument(.invalidServer(server), operation: "SMBURL.init")) {
            try SMBURL(url)
        }
    }

    @Test("an escaped delimiter in the server is not taken for a real one", arguments: [
        "do%3Bserver",
        "server%3A445",
        "server:%34%34%35",
        "us%40server",
        "bad%20host",
        "ser%00ver",
        "ser%2Fver",
        "%5B%3A%3A1%5D",
        "[fe80::1%25en0%3A445]",
        "[fe80::1%25en0%5D%3A445]",
        "[fe80::1%25en%200]",
    ])
    func rejectsEscapedDelimitersInServers(server: String) {
        #expect(throws: SMBError.invalidArgument(.invalidServer(server), operation: "SMBURL.init")) {
            try SMBURL("smb://\(server)/share")
        }
    }

    @Test("the escapes of the server are decoded once", arguments: [
        ("my%2Dserver:4445", SMBLocation(host: "my-server", port: 4445)),
        ("ol%C3%A1.test", SMBLocation(host: "ol\u{E1}.test")),
        ("a%252Db", SMBLocation(host: "a%2Db")),
        ("192.168.1.1:445", SMBLocation(host: "192.168.1.1", port: 445)),
        ("[::1]:445", SMBLocation(host: "::1", port: 445)),
    ])
    func decodesServer(server: String, location: SMBLocation) throws {
        #expect(try SMBURL("smb://\(server)/share").location == location)
    }

    @Test("the zone of an IPv6 address follows an escaped or a plain percent sign", arguments: [
        ("%25en0", "%en0"),
        ("%en0", "%en0"),
        ("%25eth0", "%eth0"),
        ("%eth0", "%eth0"),
        // Zones that start with two hexadecimal digits.
        ("%2511", "%11"),
        ("%11", "%11"),
        ("%25ab0", "%ab0"),
        ("%ab0", "%ab0"),
        ("%2525", "%25"),
        ("%25", "%25"),
        ("%25my%2Dzone", "%my-zone"),
    ])
    func decodesZones(zone: String, decoded: String) throws {
        let host = "fe80::1\(decoded)"
        #expect(try SMBURL("smb://[fe80::1\(zone)]:445/share").location == SMBLocation(host: host, port: 445))
        #expect(try SMBURL("smb://D;u@[fe80::1\(zone)]/share").location == SMBLocation(host: host, domain: "D"))
        #expect(try SMBURL("smb://fe80::1\(zone)/share").location == SMBLocation(host: host))
    }
}
