import Foundation
import SwiftSMB
import Testing

struct SMBPublicAPITests {
    @Test("public URL parser returns SwiftSMB values") func publicURLParserReturnsSwiftSMBValues() throws {
        let url = try SMBClient.parseURL("smb://CORP;alice@example.test/share/path/to/file.txt")

        #expect(url.domain == "CORP")
        #expect(url.user == "alice")
        #expect(url.server == "example.test")
        #expect(url.share == "share")
        #expect(url.path == "path/to/file.txt")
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
            dialect: .anySMB3,
            securityMode: [.signingEnabled],
            encryption: .disabled,
            signing: .disabled,
            authentication: .ntlmssp,
            transferBlockSize: 65536
        )

        #expect(configuration.timeout == 30)
        #expect(configuration.dialect == .anySMB3)
        #expect(configuration.securityMode?.contains(.signingEnabled) == true)
        #expect(configuration.encryption == .disabled)
        #expect(configuration.signing == .disabled)
        #expect(configuration.authentication == .ntlmssp)
        #expect(configuration.transferBlockSize == 65536)
    }

    @Test("configurations encoded with the legacy encryption key decode to the typed policy")
    func legacyEncryptionKeyDecodesToTypedPolicy() throws {
        func decode(_ json: String) throws -> SMBConfiguration.Encryption {
            try JSONDecoder().decode(SMBConfiguration.self, from: Data(json.utf8)).encryption
        }
        #expect(try decode("{}") == .automatic)
        #expect(try decode(#"{"requiresEncryption": false}"#) == .disabled)
        #expect(try decode(#"{"requiresEncryption": true}"#) == .required)
    }

    @Test("configuration preserves the legacy encryption coding key")
    func configurationPreservesLegacyEncryptionCodingKey() throws {
        let encoded = try JSONEncoder().encode(SMBConfiguration(encryption: .required))
        let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])

        #expect(object["requiresEncryption"] as? Bool == true)
        #expect(object["encryptionRequirement"] == nil)
        #expect(try JSONDecoder().decode(SMBConfiguration.self, from: encoded).encryption == .required)
    }

    @Test("configurations encoded with the legacy signing key decode to the typed policy")
    func legacySigningKeyDecodesToTypedPolicy() throws {
        func decode(_ json: String) throws -> SMBConfiguration.Signing {
            try JSONDecoder().decode(SMBConfiguration.self, from: Data(json.utf8)).signing
        }
        #expect(try decode("{}") == .automatic)
        #expect(try decode(#"{"requiresSigning": false}"#) == .disabled)
        #expect(try decode(#"{"requiresSigning": true}"#) == .required)
    }

    @Test("configuration keeps the legacy signing coding key")
    func configurationKeepsLegacySigningCodingKey() throws {
        let encoded = try JSONEncoder().encode(SMBConfiguration(signing: .required))
        let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])

        #expect(object["requiresSigning"] as? Bool == true)
        #expect(object["signingRequirement"] == nil)
        #expect(try JSONDecoder().decode(SMBConfiguration.self, from: encoded).signing == .required)
    }

    @Test(
        "path validation round-trips under the pathValidation key",
        arguments: SMBConfiguration.PathValidation.allCases
    )
    func pathValidationRoundTrips(_ validation: SMBConfiguration.PathValidation) throws {
        let encoded = try JSONEncoder().encode(SMBConfiguration(pathValidation: validation))
        let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])

        #expect(object["_pathValidation"] == nil)
        #expect(object["pathValidation"] as? String == (validation == .smb ? nil : validation.rawValue))
        #expect(try JSONDecoder().decode(SMBConfiguration.self, from: encoded).pathValidation == validation)
    }

    @Test("configurations without a path validation key decode to the SMB rules")
    func missingPathValidationDecodesToSMB() throws {
        let configuration = try JSONDecoder().decode(SMBConfiguration.self, from: Data(#"{"timeout": 5}"#.utf8))
        #expect(configuration.pathValidation == .smb)
        #expect(SMBConfiguration().pathValidation == .smb)
    }

    @Test("an explicit SMB path validation decodes to the default configuration")
    func explicitSMBPathValidationEqualsDefault() throws {
        let decoded = try JSONDecoder().decode(SMBConfiguration.self, from: Data(#"{"pathValidation": "smb"}"#.utf8))

        #expect(decoded == SMBConfiguration())
        #expect(decoded.hashValue == SMBConfiguration().hashValue)
        let reencoded = try JSONEncoder().encode(decoded)
        let object = try #require(JSONSerialization.jsonObject(with: reencoded) as? [String: Any])
        #expect(object["pathValidation"] == nil)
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
            timeout: 12,
            dialect: .smb3_11,
            securityMode: [.signingEnabled, .signingRequired],
            encryption: .required,
            signing: .required,
            authentication: .kerberos,
            transferBlockSize: 131_072,
            pathValidation: .ntfsOverSMB
        )
        let decoded = try JSONDecoder().decode(SMBConfiguration.self, from: JSONEncoder().encode(configuration))

        #expect(decoded == configuration)
        #expect(try JSONDecoder().decode(SMBConfiguration.self, from: Data("{}".utf8)) == SMBConfiguration())
    }

    @Test("public server and credentials are separate") func publicServerAndCredentialsAreSeparate() {
        let server = SMBLocation(host: "example.test", port: 445, domain: "CORP")
        let credentials = SMBCredentials(
            user: "alice",
            password: "secret",
            workstation: "LAPTOP"
        )

        #expect(server.host == "example.test")
        #expect(server.port == 445)
        #expect(server.domain == "CORP")
        #expect(credentials.user == "alice")
        #expect(credentials.password == "secret")
        #expect(credentials.workstation == "LAPTOP")
    }

    @Test("public open flags compose") func publicOpenFlagsCompose() {
        let options: SMBOpenFlags = [.create, .exclusive, .truncate]

        #expect(options.contains(.create))
        #expect(options.contains(.exclusive))
        #expect(options.contains(.truncate))
        #expect(!options.contains(.append))
    }

    @Test("public status values are exposed") func publicStatusValuesAreExposed() {
        #expect(SMBStatus.success.name == "SMB2_STATUS_SUCCESS")
        #expect(SMBStatus.noSuchFile.severity == .error)
        #expect(SMBStatusSeverity.warning.rawValue == 0x8000_0000)
    }

    @Test("negotiated dialect maps known raw values") func negotiatedDialectMapsKnownRawValues() {
        #expect(SMBNegotiatedDialect(rawValue: 0x0202) == .smb2_02)
        #expect(SMBNegotiatedDialect(rawValue: 0x0210) == .smb2_10)
        #expect(SMBNegotiatedDialect(rawValue: 0x0300) == .smb3_00)
        #expect(SMBNegotiatedDialect(rawValue: 0x0302) == .smb3_02)
        #expect(SMBNegotiatedDialect(rawValue: 0x0311) == .smb3_11)
        #expect(SMBNegotiatedDialect(rawValue: 0x9999) == .unknown(0x9999))
    }

    @Test("negotiated dialect round-trips its raw value") func negotiatedDialectRoundTripsRawValue() {
        for raw: UInt16 in [0x0202, 0x0210, 0x0300, 0x0302, 0x0311, 0x9999] {
            #expect(SMBNegotiatedDialect(rawValue: raw).rawValue == raw)
        }
    }

    @Test("security values model an Everyone full-control DACL")
    func securityValuesModelEveryoneFullControlDACL() {
        let entry = SMBAccessControlEntry(
            kind: .allowed,
            flags: [.objectInherit, .containerInherit],
            accessMask: .genericAll,
            trustee: .everyone
        )
        let dacl = SMBAccessControlList(entries: [entry])
        let descriptor = SMBSecurityDescriptor(discretionaryAccessControlList: dacl)

        #expect(SMBSecurityIdentifier.everyone == SMBSecurityIdentifier(identifierAuthority: 1, subauthorities: [0]))
        #expect(descriptor.discretionaryAccessControlList?.entries == [entry])
        #expect(entry.flags.contains(.objectInherit))
        #expect(entry.accessMask == .genericAll)
    }
}

@Suite("SMBLibraryVersion")
struct LibraryVersionTests {
    @Test("the linked libsmb2 reports the release SwiftSMB pins")
    func linkedVersion() {
        #expect(SMBClient.libsmb2Version == SMBLibraryVersion(major: 7, minor: 0, patch: 0))
        #expect(SMBClient.libsmb2Version.description == "7.0.0")
    }

    @Test("versions compare component by component")
    func ordering() {
        let v6_3_2 = SMBLibraryVersion(major: 6, minor: 3, patch: 2)
        let v7_0_0 = SMBLibraryVersion(major: 7, minor: 0, patch: 0)
        let v7_0_1 = SMBLibraryVersion(major: 7, minor: 0, patch: 1)
        #expect(v6_3_2 < v7_0_0)
        #expect(v7_0_0 < v7_0_1)
        #expect(!(v7_0_1 < v7_0_0))
    }
}
