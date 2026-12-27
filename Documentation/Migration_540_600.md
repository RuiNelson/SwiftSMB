# Migrating from SwiftSMB 5.4.0 to 6.0.0

> **Work in progress.** 6.0.0 is not released. This guide grows with each breaking change made on the `v600` branch.

## Before you update

While still on 5.4.0, resolve every deprecation warning that comes from SwiftSMB. 6.0.0 removes those APIs, and their
replacements already exist in 5.4.0, so you can make these changes, build, and test before you update. See
[Deprecated APIs removed](#deprecated-apis-removed).

## Update the dependency

Once 6.0.0 is released, change the requirement in `Package.swift`:

```swift
// 5.4.0
.package(url: "https://github.com/RuiNelson/SwiftSMB.git", from: "5.4.0"),

// 6.0.0
.package(url: "https://github.com/RuiNelson/SwiftSMB.git", from: "6.0.0"),
```

`from: "5.4.0"` never resolves to 6.0.0, so nothing changes in your project until you edit this line.

## Breaking changes

### Deprecated APIs removed

- **Affects:** code that still uses an API deprecated in 5.4.0
- **Compiler error:** yes

| Removed | Use instead |
|---|---|
| `SMB.Connection.negotiatedDialect` | `negotiatedDialectKind`; its `rawValue` is the raw dialect revision |
| `SMB.Configuration.requiresSigning` | `signing` |
| `SMB.Configuration` initializer with `requiresSigning:` | The initializer with `signing:` |

`signing` has the same three states as `requiresSigning`:

| `requiresSigning` | `signing` |
|---|---|
| `nil` | `.automatic` |
| `false` | `.disabled` |
| `true` | `.required` |

```swift
// 5.4.0
let configuration = SMB.Configuration(requiresSigning: true)
let revision = try await connection.negotiatedDialect

// 6.0.0
let configuration = SMB.Configuration(signing: .required)
let revision = try await connection.negotiatedDialectKind.rawValue
```

Stored configurations need no migration: `SMB.Configuration` still encodes and decodes the `requiresSigning` key.

<!--
Add one section per breaking change, in the same commit as the change. Say whether the compiler reports it: a change in
behavior that still compiles is the one adopters miss.

### <What changed>

- **Affects:** <the API, and who uses it>
- **Compiler error:** yes | no (behavior change)

<What changed and why, in one or two sentences.>

```swift
// 5.4.0

// 6.0.0
```
-->
