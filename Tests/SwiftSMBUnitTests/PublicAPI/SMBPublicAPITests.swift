import Foundation
import SwiftSMB
import Testing

struct SMBPublicAPITests {
    @Test("SMBURL parses host, port, domain, user, share, and path")
    func smbURLParsesComponents() throws {
        let url = try SMBURL("smb://CORP;alice@example.test:4445/share/path/to/file.txt")

        #expect(url.location == SMBLocation(host: "example.test", port: 4445, domain: "CORP"))
        #expect(url.user == "alice")
        #expect(url.share == "share")
        #expect(url.path == "path/to/file.txt")
    }

    @Test("a decoded timeout is positive, or infinite", arguments: [-TimeInterval.infinity, -1, 0, .nan, .infinity, 5])
    func decodedTimeout(timeout: TimeInterval) throws {
        let data = try PropertyListEncoder().encode(["timeout": timeout])
        let decode = { try PropertyListDecoder().decode(SMBConfiguration.self, from: data) }
        if timeout > 0 {
            #expect(try decode().timeout == timeout)
        }
        else {
            #expect(throws: DecodingError.self) { try decode() }
        }
    }

    @Test("SMBLocation supports string literal syntax")
    func locationStringLiteral() {
        let plain: SMBLocation = "files.example.test"
        let withPort: SMBLocation = "192.168.1.1:4445"
        let withDomain: SMBLocation = "CORP;files.example.test:445"
        let invalid: SMBLocation = "host with spaces"

        #expect(plain == SMBLocation(host: "files.example.test"))
        #expect(withPort == SMBLocation(host: "192.168.1.1", port: 4445))
        #expect(withDomain == SMBLocation(host: "files.example.test", port: 445, domain: "CORP"))
        #expect(invalid == SMBLocation(host: "host with spaces"))
    }

    @Test("public share value exposes attributes") func publicShareValueExposesAttributes() {
        let share = SMBShare(
            name: "data$",
            kind: .diskTree,
            attributes: [.hidden, .temporary],
            remark: "Private data"
        )

        #expect(share.name == "data$")
        #expect(share.kind == .diskTree)
        #expect(share.isHidden)
        #expect(share.isTemporary)
        #expect(share.remark == "Private data")
    }

    @Test("public share value exposes full information") func publicShareValueExposesFullInformation() {
        let share = SMBShare(
            name: "data",
            kind: .diskTree,
            path: #"C:\Data"#,
            permissions: [.read, .write],
            maximumUsers: 10,
            currentUsers: 2
        )

        #expect(share.path == #"C:\Data"#)
        #expect(share.permissions == [.read, .write])
        #expect(share.maximumUsers == 10)
        #expect(share.currentUsers == 2)

        let standard = SMBShare(name: "data", kind: .diskTree)
        #expect(standard.path == nil)
        #expect(standard.permissions == nil)
        #expect(standard.maximumUsers == nil)
        #expect(standard.currentUsers == nil)
    }

    @Test("public configuration can express connection options") func publicConfigurationCanExpressConnectionOptions() {
        let configuration = SMBConfiguration(
            timeout: 30,
            dialect: .atLeast(.smb3_00),
            encryption: .disabled,
            signing: .disabled,
            authentication: .ntlmssp,
            blockSize: 65536
        )

        #expect(configuration.timeout == 30)
        #expect(configuration.dialect == .atLeast(.smb3_00))
        #expect(configuration.encryption == .disabled)
        #expect(configuration.signing == .disabled)
        #expect(configuration.authentication == .ntlmssp)
        #expect(configuration.blockSize == 65536)
    }

    @Test("encryption and signing encode under their typed string keys")
    func encryptionAndSigningEncodeDirectly() throws {
        let configuration = SMBConfiguration(encryption: .required, signing: .disabled)
        let encoded = try JSONEncoder().encode(configuration)
        let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])

        #expect(object["encryption"] as? String == "required")
        #expect(object["signing"] as? String == "disabled")
        #expect(object["requiresEncryption"] == nil)
        #expect(object["requiresSigning"] == nil)
        #expect(try JSONDecoder().decode(SMBConfiguration.self, from: encoded) == configuration)
    }

    @Test(
        "path validation round-trips under the pathValidation key",
        arguments: SMBConfiguration.PathValidation.allCases
    )
    func pathValidationRoundTrips(_ validation: SMBConfiguration.PathValidation) throws {
        let encoded = try JSONEncoder().encode(SMBConfiguration(pathValidation: validation))
        let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])

        #expect(object["pathValidation"] as? String == validation.rawValue)
        #expect(try JSONDecoder().decode(SMBConfiguration.self, from: encoded).pathValidation == validation)
    }

    @Test("configurations without a path validation key decode to the SMB rules")
    func missingPathValidationDecodesToSMB() throws {
        let configuration = try JSONDecoder().decode(SMBConfiguration.self, from: Data(#"{"timeout": 5}"#.utf8))
        #expect(configuration.pathValidation == .smb)
        #expect(SMBConfiguration().pathValidation == .smb)
    }

    @Test("an unknown path validation decodes to the SMB rules")
    func unknownPathValidationDecodesToSMB() throws {
        let json = #"{"pathValidation": "fat32OverSMB", "timeout": 7}"#
        let decoded = try JSONDecoder().decode(SMBConfiguration.self, from: Data(json.utf8))

        #expect(decoded.pathValidation == .smb)
        #expect(decoded == SMBConfiguration(timeout: 7))
    }

    @Test("every configuration field survives an encode and decode")
    func configurationRoundTrips() throws {
        let configuration = SMBConfiguration(
            timeout: 12.5,
            dialect: .exact(.smb3_11),
            encryption: .required,
            signing: .required,
            authentication: .ntlmssp,
            blockSize: 131_072,
            pathValidation: .ntfsOverSMB
        )
        let decoded = try JSONDecoder().decode(SMBConfiguration.self, from: JSONEncoder().encode(configuration))

        #expect(decoded == configuration)
        #expect(try JSONDecoder().decode(SMBConfiguration.self, from: Data("{}".utf8)) == SMBConfiguration())

        for preference in SMBConfiguration.DialectPreference.allCases {
            let encoded = try JSONEncoder().encode(SMBConfiguration(dialect: preference))
            #expect(try JSONDecoder().decode(SMBConfiguration.self, from: encoded).dialect == preference)
        }
    }

    @Test("infinity timeout encodes as omitted and decodes as nil")
    func infinityTimeoutEncodesSafelyToJSON() throws {
        let encoded = try JSONEncoder().encode(SMBConfiguration(timeout: .infinity))
        let decoded = try JSONDecoder().decode(SMBConfiguration.self, from: encoded)
        #expect(decoded.timeout == nil)
    }

    @Test("public server and credentials are separate")
    func publicServerAndCredentialsAreSeparate() {
        let server = SMBLocation(host: "example.test", port: 445, domain: "CORP")
        let credentials = SMBCredentials(
            user: "alice",
            password: "super-secret-password",
            workstation: "LAPTOP"
        )

        #expect(server.host == "example.test")
        #expect(server.port == 445)
        #expect(server.domain == "CORP")
        #expect(credentials.user == "alice")
        #expect(credentials.password == "super-secret-password")
        #expect(credentials.workstation == "LAPTOP")
    }

    @Test("public open flags compose") func publicOpenFlagsCompose() {
        let options: SMBFile.OpenFlags = [.create, .exclusive, .truncate]

        #expect(options.contains(.create))
        #expect(options.contains(.exclusive))
        #expect(options.contains(.truncate))
        #expect(!options.contains(.append))
    }

    @Test("public status values are exposed") func publicStatusValuesAreExposed() {
        #expect(SMBStatus.success.name == "SMB2_STATUS_SUCCESS")
        #expect(SMBStatus.noSuchFile.severity == .error)
        #expect(SMBStatus.Severity.warning.rawValue == 0x8000_0000)

        let unknown = SMBStatus(rawValue: 0xC0FF_FFFF)
        #expect(!unknown.isKnown)
        #expect(unknown.name.contains("0xC0FFFFFF"))
        #expect(!unknown.description.contains("\t"))
    }

    @Test("dialect maps raw values, compares, and round-trips Codable")
    func dialectMapsRawValues() throws {
        #expect(SMBConfiguration.Dialect(rawValue: 0x0202) == .smb2_02)
        #expect(SMBConfiguration.Dialect(rawValue: 0x0210) == .smb2_10)
        #expect(SMBConfiguration.Dialect(rawValue: 0x0300) == .smb3_00)
        #expect(SMBConfiguration.Dialect(rawValue: 0x0302) == .smb3_02)
        #expect(SMBConfiguration.Dialect(rawValue: 0x0311) == .smb3_11)
        #expect(SMBConfiguration.Dialect.smb2_10.isSMB2)
        #expect(!SMBConfiguration.Dialect.smb2_10.isSMB3)
        #expect(SMBConfiguration.Dialect.smb3_11.isSMB3)
        #expect(SMBConfiguration.Dialect.smb3_11.description == "SMB 3.1.1")
        #expect(SMBConfiguration.Dialect.smb2_02 < .smb2_10)
        #expect(SMBConfiguration.Dialect.smb2_10 < .smb3_00)
        #expect(SMBConfiguration.Dialect.smb3_00 < .smb3_02)
        #expect(SMBConfiguration.Dialect.smb3_02 < .smb3_11)

        #expect(SMBConfiguration.Dialect(rawValue: 0x9999) == nil)

        for dialect in SMBConfiguration.Dialect.allCases {
            let encoded = try JSONEncoder().encode(dialect)
            #expect(try JSONDecoder().decode(SMBConfiguration.Dialect.self, from: encoded) == dialect)
        }
    }

    @Test("dialect preference covers every dialect and has a stable encoding")
    func dialectPreferenceEncoding() throws {
        #expect(SMBConfiguration.DialectPreference.allCases.count == 1 + 2 * SMBConfiguration.Dialect.allCases.count)

        let encodings: [(SMBConfiguration.DialectPreference, String)] = [
            (.any, #""any""#),
            (.atLeast(.smb3_00), #""atLeast:smb3_00""#),
            (.exact(.smb3_11), #""exact:smb3_11""#),
        ]
        for (preference, text) in encodings {
            #expect(try String(decoding: JSONEncoder().encode(preference), as: UTF8.self) == text)
        }

        for text in [#""atLeast:0x9999""#, #""exact:""#, #""smb3_11""#, "311"] {
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(SMBConfiguration.DialectPreference.self, from: Data(text.utf8))
            }
        }
    }

    @Test("security values model an Everyone full-control DACL and SID string conversion")
    func securityValuesModelEveryoneFullControlDACL() {
        let entry = SMBSecurityDescriptor.AccessControlEntry(
            kind: .allowed,
            flags: [.objectInherit, .containerInherit],
            accessMask: .genericAll,
            trustee: .everyone
        )
        let dacl = SMBSecurityDescriptor.AccessControlList(entries: [entry])
        let descriptor = SMBSecurityDescriptor(discretionaryAccessControlList: dacl)

        #expect(
            SMBSecurityDescriptor.SID.everyone
                == SMBSecurityDescriptor.SID(identifierAuthority: 1, subauthorities: [0])
        )
        #expect(SMBSecurityDescriptor.SID.everyone.description == "S-1-1-0")
        #expect(SMBSecurityDescriptor.SID("S-1-1-0") == .everyone)
        #expect(
            SMBSecurityDescriptor.SID("S-1-5-21-3623811015-3361044348-30300820-1013")?.description
                == "S-1-5-21-3623811015-3361044348-30300820-1013"
        )
        #expect(SMBSecurityDescriptor.SID("not-a-sid") == nil)
        #expect(descriptor.discretionaryAccessControlList?.entries == [entry])
        #expect(entry.flags.contains(.objectInherit))
        #expect(entry.accessMask == .genericAll)
    }

    @Test("transfer errors expose readable localized descriptions")
    func transferErrorsHaveDescriptions() {
        let error = SMBFileTransferErrors.remoteFileAlreadyExists(path: "docs/report.pdf")
        #expect(error.description.contains("docs/report.pdf"))
        #expect(error.errorDescription == error.description)
    }
}

@Suite("SMBClient.LibraryVersion")
struct LibraryVersionTests {
    @Test("the linked libsmb2 reports the release SwiftSMB pins")
    func linkedVersion() {
        #expect(SMBClient.libsmb2Version == SMBClient.LibraryVersion(major: 7, minor: 0, patch: 0))
        #expect(SMBClient.libsmb2Version.description == "7.0.0")
    }

    @Test("versions compare component by component")
    func ordering() {
        let v6_3_2 = SMBClient.LibraryVersion(major: 6, minor: 3, patch: 2)
        let v7_0_0 = SMBClient.LibraryVersion(major: 7, minor: 0, patch: 0)
        let v7_0_1 = SMBClient.LibraryVersion(major: 7, minor: 0, patch: 1)
        #expect(v6_3_2 < v7_0_0)
        #expect(v7_0_0 < v7_0_1)
        #expect(!(v7_0_1 < v7_0_0))
    }
}
