# SwiftSMB Agent Notes

## Project Overview

SwiftSMB is a Swift Package Manager library that wraps `libsmb2` to access SMB shares from Swift. It is cross-platform: Apple platforms, Linux, Android, and Windows are built in CI (Windows on an x86_64 runner).

The user-facing documentation is a DocC website (see "Documentation" below): articles and tutorials in the `.docc` catalogs, and the API reference generated from the doc comments. `README.md` keeps quick examples. Keep them in sync when public APIs change.

## Project Tree

```text
.
├── Package.swift                             # Swift Package Manager manifest.
├── build-docs.sh                             # Builds the DocC website of the three modules (see "Documentation").
├── Sources
│   ├── libsmb2                               # SwiftPM glue for the `libsmb2` C target, whose sources are in Vendored/libsmb2-SwiftSMB.
│   │   ├── include                           # Public headers: module map (module `SMB2`), config.h selector, forwarders into the fork.
│   │   └── xcode_compat.c                    # Weak `__llvm_profile_runtime` so the dynamic product links with coverage.
│   ├── SwiftSMB
│   │   ├── SwiftSMB.docc                     # DocC catalog: landing page, Articles/, Tutorials/, Resources/ (images, and code/ for the tutorials' listings).
│   │   ├── Bridge                            # Internal libsmb2 bridge; no public API here.
│   │   │   ├── Extensions
│   │   │   │   ├── Int.swift                 # Extensions to `Int`.
│   │   │   │   ├── OptionalString.swift      # Extensions to `String?`. (No `?` in file names: Windows forbids it.)
│   │   │   │   └── SMBError+Bridge.swift     # SMBError bridge factory and check() helper.
│   │   │   ├── Bridge.swift                  # High-level async POSIX-like bridge calls on per-context queues.
│   │   │   ├── BridgeTypes.swift             # Bridge structs/enums/options nested under `extension Bridge`.
│   │   │   ├── Bridge-Cancel.swift           # SMB2 CANCEL for requests that wait on the server.
│   │   │   ├── Bridge-Compound.swift         # Compound: open an item, act on it and close it in one round trip, with raw commands.
│   │   │   ├── Bridge-Connect.swift          # Connecting to a share: all the server's addresses, one deadline, cancellation.
│   │   │   ├── Bridge-Directory.swift        # Listing directories page by page, and their entries.
│   │   │   ├── Bridge-FilesystemStat.swift   # Capacity, volume and filesystem name, flags: raw filesystem queries.
│   │   │   ├── Bridge-Inspection.swift       # What the server tells about an item that libsmb2 has no function for: effective access, canonical path, named streams.
│   │   │   ├── Bridge-Links.swift            # Symlink read/create bridge calls.
│   │   │   ├── Bridge-Locks.swift            # Byte-range lock bridge calls.
│   │   │   ├── Bridge-Overlapped.swift       # Positional reads/writes and stats that share the connection in batches.
│   │   │   ├── Bridge-Notifications.swift    # Directory change-notification bridge calls, and idle servicing.
│   │   │   ├── Bridge-Open.swift             # Opening files with the raw command: flags, sharing, leases, and links left to the client.
│   │   │   ├── Bridge-Platform.swift         # Per-platform pieces: Winsock start-up, waiting on the socket (poll / WSAPoll).
│   │   │   ├── Bridge-Rename.swift           # Rename that has the server replace its destination.
│   │   │   ├── Bridge-Security.swift         # Security descriptors: reading, setting, and their wire format.
│   │   │   ├── Bridge-Snapshots.swift        # Snapshots of a share, and the guard against changing it through one.
│   │   │   ├── Bridge-Sparse.swift           # Sparse files: control codes on an open file.
│   │   │   ├── Bridge-Stat.swift             # Metadata of items: file times, node types, stat, setting dates and attributes.
│   │   │   ├── Bridge-OpLockBreaks.swift     # Oplock/lease break callback, routing handler, and lease acknowledgements.
│   │   │   ├── Bridge-ShareEnum.swift        # IPC$ share enumeration bridge calls.
│   │   │   ├── Bridge-URL.swift              # SMB URL parsing bridge calls.
│   │   │   └── ReplyReader.swift             # Bounds-checked reading of the replies decoded in Swift.
│   │   └── PublicAPI                         # User-facing API: top-level types with the SMB prefix and the types nested in them, shaped like SwiftSFTP's.
│   │       ├── SMBClient+Connection.swift    # init (connects), listShares, parseURL, and context configuration.
│   │       ├── Protocols                     # SMBClientProtocol, SMBFileProtocol, SMBClientWithCache, SMBTypealiases (FileOffset, FileSize, SMBClient.TransferProgress).
│   │       ├── SMBFileTypes.swift            # Nested in SMBFile: OpenFlags, Sharing, SeekOrigin, LockMode, OpLock (and its LeaseState), NamedStream.
│   │       ├── SMBFileTransferErrors.swift   # Errors of transfers and copies about the files themselves.
│   │       ├── SMBConfiguration.swift        # Server, credentials, and connection configuration.
│   │       ├── SMBClient.swift               # Connection handle, state, and primitive bridge operations.
│   │       ├── SMBClient+KeepAlive.swift     # startKeepAlive/stopKeepAlive on SMBClient, and the keep-alive's connection glue.
│   │       ├── KeepAlive.swift               # SMBKeepAliveConfiguration/KeepAliveProblem, and the connection-independent engine.
│   │       ├── SMBClient+Conveniences.swift  # Connection convenience methods built from primitives.
│   │       ├── SMBClient+LoadFile.swift      # loadFile, in blocks that each open and close the file.
│   │       ├── SMBClient+Snapshots.swift     # snapshots() and fork(at:).
│   │       ├── SMBSnapshot.swift             # A snapshot, by its name.
│   │       ├── SMBClient+Transfers.swift     # Upload/download and stream transfer convenience methods.
│   │       ├── SMBClient+CompareFiles.swift  # Block-by-block file comparison (remote/remote, local/remote).
│   │       ├── SMBFile.swift                 # OOP file handle.
│   │       ├── SMBFile+Sparse.swift          # Sparse files: setSparse, zero, allocatedRanges.
│   │       ├── SMBDirectory.swift            # OOP directory handle.
│   │       ├── SMBDirectory+Conveniences.swift # Directory convenience methods built from primitives.
│   │       ├── Notify.swift                  # AsyncSequence-based public SMB directory notifications.
│   │       ├── OpLockBreak.swift             # Per-file oplock/lease breaks (AsyncSequence), acknowledgement, routing.
│   │       ├── LibraryVersion.swift          # SMBClient.LibraryVersion and SMBClient.libsmb2Version.
│   │       ├── SMBTypes.swift                # Public value types.
│   │       ├── SMBError.swift                # Public error type.
│   │       ├── SMBError+InvalidArgument.swift # Typed invalid-argument operations and causes.
│   │       ├── SMBStatus.swift               # SMBStatus and SMBStatusSeverity.
│   │       ├── Cache                         # Block-level read cache (port of SwiftSFTP's).
│   │       │   ├── SMBBlockLevelReadCache.swift # SMBBlockLevelReadCache protocol: the contract a connection reports to.
│   │       │   ├── SMBClient+Cache.swift     # attachCache/detachCache/hasCacheAttached; internal SMBCacheAttachment.
│   │       │   ├── SMBCache.swift            # SMBCache: namespace of the types below and of those in Storage.
│   │       │   ├── SMBCache+RequestID.swift  # SMBCache.RequestID: ties a lookup to its store and requestEnded.
│   │       │   ├── SMBCache+CachedStat.swift # SMBCache.CachedStat: a stat answered by a cache.
│   │       │   ├── SMBCache+BlockSource.swift # SMBCache.BlockSource: downloaded or uploaded bytes.
│   │       │   ├── SMBClient+CacheReports.swift # withCacheRequest; change/rename reporting helpers on SMBClient.
│   │       │   ├── SMBFile+Cache.swift       # SMBFile reads through the cache; write, stat, and close reports.
│   │       │   ├── MemoryPressureObserver.swift # Darwin memory-pressure source on its own serial queue.
│   │       │   ├── OpenFileRegistry.swift    # Files open per attachment: rebased by renames, silenced by deletes, overlap tracking.
│   │       │   ├── ProcessUniqueCounter.swift # Lock-protected counter behind the cache identifiers.
│   │       │   ├── ReferenceCache            # SMBReferenceCache and its Configuration/TrustPolicy/MetadataPolicy/PathMatching.
│   │       │   │   ├── CachePath.swift       # Share-relative path normalization; exact, case-insensitive, and equivalence keys.
│   │       │   │   ├── Generations.swift     # ChangeLog, RequestLog, and PathIndex (subtree lookups without full scans).
│   │       │   │   ├── SMBReferenceCache+Checks.swift # statOnServer/sampleBlocks checks; grid sample plan and bisection positions.
│   │       │   │   └── SMBReferenceCache+Entries.swift # FileEntry, FileVersion, stored stats and listings.
│   │       │   └── Storage                   # SMBCache.Storage, SMBCache.FileID, ByteRanges; SMBCache.InMemoryStorage (+ FileBlocks).
│   │       └── Util
│   │           ├── BlockWindow.swift         # Sliding window of blocks in flight, consumed in order.
│   │           ├── Date+.swift               # Date helpers for SMB timestamp values.
│   │           ├── CustomStringConvertible+.swift # hex, for the descriptions of statuses.
│   │           ├── PathValidation.swift      # Share-name and share-relative path validation.
│   │           ├── Protected.swift           # Mutex/NSLock-backed state wrapper for Sendable handles.
│   │           └── ProtectedHandle.swift     # Protected<Handle?> wrapper shared by SMBFile/SMBDirectory/SMBClient.
│   ├── SwiftSMBAVFoundation                  # Optional AVFoundation integration (empty on watchOS/Linux/Android). Has its own .docc catalog.
│   │   ├── SMBClient+AVFoundation.swift      # Public makeAsset/makePlayerItem on SMBClientProtocol.
│   │   ├── MediaResourceLoader.swift         # AVAssetResourceLoaderDelegate serving byte ranges with positional reads.
│   │   └── SMBMediaAsset.swift               # AVURLAsset subclass that retains its loader; custom URL scheme.
│   └── SwiftSMBEXIFKit                       # Optional EXIFKit integration; re-exports EXIFKit. Has its own .docc catalog.
│       ├── Access.swift                      # Public EXIFKit/SMBFileProtocol/SMBClientProtocol read, edit, and strip APIs.
│       ├── Exports.swift                     # `@_exported import EXIFKit`.
│       ├── SMBFileHandleForEXIFKit.swift     # Internal AbstractFileHandle over an SMBFile, with positional I/O.
│       └── SMBFileHandleForEXIFKitError.swift # Public errors neither SwiftSMB nor EXIFKit describe.
├── Tests
│   ├── SwiftSMBUnitTests                     # Unit tests (no server needed); always run in CI.
│   │   ├── Bridge
│   │   │   ├── ConnectionConfigurationTests.swift # Context configuration unit tests.
│   │   │   ├── ConnectTests.swift        # Deadline, cancellation, and address fallback of connects, against local listeners.
│   │   │   ├── AllocatedRangesTests.swift # Allocated ranges of a sparse file, as they travel.
│   │   │   ├── CreateContextTests.swift  # The contexts of an open and of its answer, as they travel.
│   │   │   ├── FilesystemStatDecodingTests.swift # Filesystem information replies and what SMBFilesystemStat makes of them.
│   │   │   ├── LinkOnPathTests.swift     # Links the server leaves to the client, and the path that leads past them.
│   │   │   ├── NamedStreamTests.swift    # Streams of an item as they travel, and their names.
│   │   │   ├── OpenRequestTests.swift    # What an open asks for, by flags and options.
│   │   │   ├── ReplyReaderTests.swift    # Fields of a reply, and those past its end.
│   │   │   ├── SecurityDescriptorCodingTests.swift # Security descriptors as they travel.
│   │   │   ├── StatDecodingTests.swift   # File times, node types, metadata and directory entries as they travel.
│   │   │   └── TypeTests.swift               # Value types, errors, and enum raw-value unit tests.
│   │   └── PublicAPI
│   │       ├── Cache                         # ByteRanges, identifiers, attach API, OpenFileRegistry, ReferenceCache unit/edge/path-matching/fuzz, InMemoryCacheStorage.
│   │       │   ├── CacheSimulation.swift     # Simulated client steps around a real ReferenceCache and OpenFileRegistry.
│   │       │   ├── SimulatedServer.swift     # Miniature SMB share: name folding, Samba refusals, history for checks.
│   │       │   └── ReferenceCacheSimulationTests.swift # Randomized simulation runs (SWIFTSMB_CACHE_FUZZ_SEED/_SCALE/_LOG_LINES).
│   │       ├── FileCompareTests.swift        # compareFiles block grid, scan order, and comparison loop.
│   │       ├── SMBSnapshotTests.swift        # Names of snapshots, their list as it travels, and where links lead.
│   │       └── SMBPublicAPITests.swift       # URL parsing and public value type tests.
│   └── SwiftSMBTests                         # Integration tests; need the Docker test server.
│       ├── AVFoundation                      # SwiftSMBAVFoundation integration tests.
│       │   ├── SMBMediaAssetTests.swift      # Asset loading, frame decoding, playback readiness, errors, teardown.
│       │   └── TestMovie.swift               # Generates a small H.264 movie at test time; remuxes long copies of it.
│       ├── Bridge                            # Bridge-level Samba integration tests.
│       │   ├── CancelTests.swift             # SMB2 CANCEL of pending notify requests.
│       │   ├── CompoundTests.swift           # What a compound leaves behind on the server.
│       │   ├── ConnectionTests.swift         # Context configuration and connection lifecycle tests.
│       │   ├── DirectoryTests.swift          # Directory create, remove, and list tests.
│       │   ├── FileTests.swift               # File open, read, write, seek, and stat tests.
│       │   ├── IntegrationSupport.swift      # Shared helpers and server credentials for integration tests.
│       │   ├── OpLockTests.swift             # Oplock and lease bridge tests.
│       │   └── ShareTests.swift              # Share enumeration and info tests.
│       ├── Cache                             # Block-level cache integration tests.
│       │   ├── RecordingCache.swift          # Cache that records every call; used to check what each operation reports.
│       │   ├── BlockLevelCacheTests.swift    # Reads served from the cache, fork inheritance, detach, open files after detach.
│       │   ├── CacheBypassTests.swift        # Named streams and files shared for deletion, which the cache has no say in.
│       │   ├── CacheReportsTests.swift       # Operation → cache calls, including failure paths.
│       │   ├── EXIFKit+Cache.swift           # EXIFKit edits through a cached connection.
│       │   ├── GatedCache.swift              # ReferenceCache wrapper that holds chosen calls; withCachedConnections helpers.
│       │   ├── ReferenceCacheIntegrationTests.swift # statOnServer/sampleBlocks checks and the control connection's lifetime against the server.
│       │   ├── ReferenceCacheRaceIntegrationTests.swift # Orderings forced with GatedCache on the live server.
│       │   ├── ReferenceCacheDifferentialIntegrationTests.swift # Random operations, cached vs uncached connection.
│       │   ├── ReferenceCachePolicyIntegrationTests.swift # Trust and metadata policies through a live connection.
│       │   └── StalledConnection+Cache.swift # Cache reports on a connection stalled behind a blocking lock.
│       ├── Cookbook                          # README/docs example coverage.
│       ├── EXIFKit                           # SwiftSMBEXIFKit integration tests.
│       ├── PublicAPI                         # Public API integration tests.
│       │   ├── SMBConnectionAuthTests.swift  # Authentication and connection setup tests.
│       │   ├── SMBConnectionCompareTests.swift # compareFiles public API tests.
│       │   ├── SMBConnectionCopyFileTests.swift # copyFile overwrite, progress, and cancellation tests.
│       │   ├── SMBConnectionDirectoryTests.swift # Directory convenience public API tests.
│       │   ├── SMBConnectionFileTests.swift  # File convenience public API tests.
│       │   ├── SMBConnectionTransferTests.swift # Upload/download convenience public API tests.
│       │   ├── SMBDirectoryReadingTests.swift # Directories read in parts, and exact dates.
│       │   ├── SMBFilesystemStatIntegrationTests.swift # filesystemStat values, paths, dialects, sealing.
│       │   ├── SMBInspectionTests.swift      # accessRights and canonicalPath.
│       │   ├── SMBSecurityTests.swift        # Security descriptors: reading, setting, setting back.
│       │   ├── SMBSnapshotIntegrationTests.swift # Snapshots: listing, reading, and every change they refuse.
│       │   ├── SMBSparseFileTests.swift      # setSparse, zero, allocatedRanges.
│       │   ├── SMBFileLockTests.swift        # File byte-range lock public API tests.
│       │   ├── SMBFileOpLockTests.swift      # File oplock/lease public API tests.
│       │   ├── SMBLoadFileTests.swift        # loadFile: sizes, dialects, changes meanwhile, nothing left open.
│       │   ├── SMBNotifyTests.swift          # Notification public API and integration tests.
│       │   ├── SMBOpenFileTests.swift        # openFile: sharing, named streams, links.
│       │   └── SMBPublicAPIIntegrationTests.swift # Connection-level public API integration tests.
│       └── Utils
├── TestServer                                # Docker Samba server for integration tests.
└── Vendored
    └── libsmb2-SwiftSMB                      # Git submodule: our libsmb2 fork (MODS.md lists its changes to upstream).
```

## Bridge Layer

- `Bridge` is a `class` (not a namespace enum) with all-static methods. All bridge types (e.g., `Context`, `FileHandle`, `OpenOptions`) are nested inside `Bridge` via `extension Bridge { ... }` in `BridgeTypes.swift`.
- Outside the `Bridge` class, reference bridge types with the `Bridge.` prefix (e.g., `Bridge.SMB2Context`). Inside the class or its extensions, types resolve without prefix.
- Keep `Bridge.swift` focused on the high-level POSIX-like API described in `Vendored/libsmb2-SwiftSMB/include/smb2/libsmb2.h`, exposed as `async` functions.
- Bridge functions should expose Swift-shaped arguments and return values (`String`, `Bool`, `Int`, `FileOffset`, `FileSize`, Swift structs/enums/options) and convert to C types only at the boundary. No `smb2_*` C type appears in a non-private bridge signature, except the handles' own `requireRaw`/`takeRaw` accessors and the decoding helpers that unit tests feed raw buffers.
- Every bridge function takes the context as its first argument, labelled `context:` (`close(context:file:)`, `setTimeout(context:seconds:)`, `perform(context:_:)`). Values follow with descriptive labels.
- Follow the Swift API Design Guidelines: no `get` prefix, even where the C function has one (`dialect(context:)` wraps `smb2_get_dialect`, `sessionID(context:)` wraps `smb2_get_session_id`).
- Do not expose raw C flags or values as plain integers. Use Swift `enum`, `OptionSet` or `RawRepresentable` types instead. Examples: `Bridge.OpenFlags`, `Bridge.SecurityMode`, `Bridge.AuthenticationMethod`, `Bridge.DialectPreference`, `Bridge.DialectRevision`, `Bridge.FileAttributes`, `Bridge.FileTime`.
- Read or write `smb2_context` fields that libsmb2 has no accessor for only through `Bridge.Context` (`commandTimeoutSeconds`, `configuredSecurityMode`, `clearError()`, `clearErrorString()`), never through `context.raw.pointee` elsewhere. Tests may inspect `raw.pointee` directly.
- C return values that signal errors through negative `errno` values or `NULL` should become `throw`.
- Keep SMB/NT status handling granular. Public status values live in the `SMBStatus` struct (`SMBStatus.Severity` nested); unknown NTSTATUS values preserve their raw value directly in `SMBStatus(rawValue:)` inside `SMBError.ntStatus`.
- `Bridge.Context` is a `final class` that owns the C pointer, the context's serial queue, and a queue-confined liveness flag. Pass it as a normal parameter; avoid `inout`, `borrowing`, or `consuming`.
- Path separator: `libsmb2` accepts `/` (POSIX-style) in its public API but converts to `\` (Windows-style) internally before sending SMB2 requests to the server (see `libsmb2.c:smb2_rename` and `smb2-cmd-create.c`). Use `/` in the Swift public API and bridge layer.
- `libsmb2` contexts are not safe to service concurrently. Every bridge function that touches a shared context is `async` and runs its body on that context's serial queue through `Bridge.perform(context:_:)`. The private `_name` functions hold the synchronous C calls and must only run on the context queue, or on a context that is never shared (such as `Bridge.parseURL`'s private context). Notification watcher bridge calls (`notifyChange`, `serviceEvents`, `cancel`, and close) follow the same rule.
- Positional reads and writes and stats are the exception to one operation per `perform`: `Bridge.performOverlapped` puts consecutive ones in one `OverlappedBatch`, a single block on the context queue that sends them as SMB credits allow and answers each caller as its reply arrives. Requests made while the batch runs join it, until any other operation is enqueued: that closes the batch, so nothing overtakes anything. Enqueue only through `Context.enqueue`/`enqueueOverlapped`, never `context.queue.async`, or that order is lost.
- Requests of a batch carry no libsmb2 timeout (`Context.queueWithoutTimeout`), since they wait behind the payload of others: `Bridge.serve` fails them when the connection makes no progress for the command timeout. A cancelled read is abandoned, not taken back; `Bridge.settleWithdrawnRequests` receives its late reply before the next exclusive operation, whose own timeout and credits it would otherwise eat. libsmb2 shortens `smb2_read_async` to the credits it has, and with none sends an empty read that looks like the end of the file. A write is never abandoned.
- Operations on different contexts run in parallel. `smb2_init_context` seeds the process-wide `srandom` state, so creating and destroying contexts runs under `Bridge.lifecycleLock`. (Since libsmb2 7.0.0 client contexts no longer go on the `active_contexts` list; only contexts a server accepts do.) When wrapping new libsmb2 APIs, check them for other process-wide state and serialize it the same way.
- `smb2_random_bytes` (NTLMv2 client challenge, SMB 3.1.1 preauth salt, client GUID, the nonce of every sealed PDU) needs a strong random source, or it falls back to `random()`, which is predictable and not thread-safe. On Apple platforms the fork's `include/apple/config.h` (upstream's) enables `HAVE_ARC4RANDOM_BUF`. On Linux, the fork's `include/linux/config.h` (ours, MODS.md M5) enables `HAVE_GETRANDOM`/`HAVE_SYS_RANDOM_H` and `HAVE_DEV_URANDOM`, and on Android only `HAVE_DEV_URANDOM`. Linux cannot use `apple/config.h`, which defines `HAVE_SOCKADDR_LEN` unconditionally. Keep these defined when touching either config.
- SMB3 crypto comes from the fork (its `MODS.md` has the details). On Apple platforms AES runs on CommonCrypto (M1), signing (AES-128-CMAC) reuses one `CCCryptor` per thread (M2, ~110 to ~1200 MB/s on an M4), and AES-128-CCM sealing runs as whole-message AES-CBC plus AES-CTR (M3, ~70 to ~2200 MB/s). Linux and Android use libsmb2's reference AES for signing and CCM; GCM does not use it (see the next note). A guest session has no session key, so `encryption: .required` always fails for guests.
- AES-128-GCM and AES-256-GCM (SMB 3.1.1) work on every platform without OpenSSL (M4): `Package.swift` defines `HAVE_BUILTIN_AES_GCM` (on the command line, because the BearSSL wrappers must not include `config.h`), and the fork's `lib/aes-gcm.c` seals with BearSSL's GCM over BearSSL's constant-time AES (`aes_ct64`); only AES-128-GCM with CommonCrypto uses libsmb2's AES. Never define `HAVE_OPENSSL`. On Apple platforms `Bridge.createContext()` first installs CryptoKit's `AES.GCM` through `swiftsmb_set_gcm_seal()` (`Bridge-GCM.swift`, module `SMB2.GCM`), so none of the routes below runs there. Everywhere else the order is: on Linux (not Android), the system's `libcrypto`; then the CPU's AES instructions; then BearSSL's software GCM. On Linux, `Package.swift` also defines `SMB2_GCM_DLOPEN_OPENSSL` and links `dl`: the fork's `lib/aes-gcm-dlopen.c` (M6) seals through the system's `libcrypto` when there is one (loaded with `dlopen`, never linked, so no OpenSSL license reaches the library), and otherwise the CPU's AES instructions seal it (M7, on every non-Apple platform: the fork's own `lib/aes-gcm-armv8.c` with the ARMv8 AES and PMULL instructions on AArch64, BearSSL's AES-NI and PCLMULQDQ code on x86 and x86-64; detected at run time with `getauxval(AT_HWCAP)` or CPUID, and used only after a once-per-process self-check against BearSSL's software GCM passes, so no flag in `Package.swift`). BearSSL's software GCM seals only when none of those is available, and is the only one on 32-bit Arm and on a CPU without the instructions. The server chooses the cipher: Samba prefers AES-128-GCM on SMB 3.1.1. To test another one, set `server smb3 encryption algorithms` in the test server's `smb.conf` and run `smbcontrol all reload-config`; `swiftsmb_set_gcm_seal(nil)` in a test removes the CryptoKit hook, so the library uses the next route (on macOS BearSSL's software GCM, with libsmb2's CommonCrypto AES for AES-128). `SMBEncryptionTests` round-trips data over sealed and signed sessions. The fork's own C tests for the GCM backends are `Vendored/libsmb2-SwiftSMB/tests/swiftsmb-aes-gcm/run.sh` (see M7 in its `MODS.md`); run them after touching the GCM code or updating BearSSL.
- Never run blocking libsmb2 calls on the Swift concurrency cooperative thread pool; always hop to the context queue.
- Connects go through `smb2_connect_share_async` and a loop of our own (`Bridge-Connect.swift`), never `smb2_connect_share`: that one waits for one address at a time, so a silent address (a filtered IPv6 one) uses up the deadline, and it cannot be interrupted. The loop tries the next address while the current ones are silent (`smb2_get_fds`, and `smb2_service_fd` with no socket, every 100 ms), polls all of them, and reads libsmb2's array again on every turn, since servicing reallocates it. libsmb2 ends the whole connect when it services a failed attempt and has no address left, so the loop keeps a failed socket aside while others are pending.
- A connect has one monotonic deadline, from the end of the name lookup to the tree connect: the command timeout, or `Bridge.defaultConnectTimeoutSeconds` when it is `0`. It expires with the status `smb2_connect_share` gave: `SMBStatus.shutdown` with a message that contains "Timeout" while no address has answered (CSRouter tells it from other failures by that message), and `SMBStatus.ioTimeout` afterwards. A connect that ends unfinished (cancelled, expired, connection lost) destroys its context; one the server refuses leaves it usable.
- `SMBClient.init`, `fork()` and `listShares` run through `Bridge.performConnecting`, which answers a cancelled caller at once, even during `getaddrinfo`, which nothing can interrupt. The context's queue then finishes on its own and destroys the context, so after a failed connect only call `Bridge.destroyContextInBackground`: awaiting `destroyContext` would wait for the lookup.
- Loops that service a context themselves (`Bridge.serviceUntilFinished`, `Bridge.serviceEvents`) must fail when `smb2_get_fd` is negative: `smb2_service` returns success without a connection and `poll` ignores negative descriptors, so they would spin forever and block the context queue.
- Commands that pass `Unmanaged.passRetained(state)` as callback data must balance it with `Bridge.releaseWhenFinished`: libsmb2 can invoke a queued PDU's callbacks after the caller stopped waiting (e.g. `SMB2_STATUS_SHUTDOWN` on destroy after a network error), so unfinished state is leaked rather than freed.
- Since libsmb2 7.0.0 every `smb2fh` is linked into a list on its context, and `smb2_destroy_context` frees the ones still open. Never `free()` a raw handle from Swift: only `smb2_close_async`'s callback or the destroy sweep may release it. A plain `free()` leaves a dangling list entry that destroy later frees again. When `smb2_close_async` fails, leave the handle to the destroy sweep.
- `Bridge.shutdown(_:)` disconnects, closes, and destroys a context in one queue operation. Never split those steps across separate `perform` calls, or another operation can run on a half-torn-down context.
- The notify watcher services its context with a zero-timeout poll and waits between polls off the queue (`Task.sleep`), so an idle watcher never holds its connection's queue.
- `Bridge.perform(context:_:)` reports `SMBMisuseError.clientUsedAfterClosing` (via `smbMisuse`, asserting in Debug and throwing in Release) once the context has been destroyed instead of touching freed memory. It captures `SMBMisuseScope.assertsOnMisuse` before hopping to the GCD queue. It does not check task cancellation, so cleanup (closing handles, removing temporary files) still runs in cancelled tasks.
- `deinit` cannot await. Use the `…InBackground` helpers (`teardownInBackground`, `closeInBackground`, `closeDirInBackground`, `cancelInBackground`), which enqueue on the context queue; FIFO order guarantees that handle cleanup enqueued first runs before a later teardown.
- The bridge intentionally exposes a one-shot raw-PDU notification primitive. The public layer owns the directory handle, re-arms requests for continuous watching, cancels pending requests before close/context teardown, and services the context while the watcher is active.
- Cancelling a notify request (`Bridge.cancel`) marks its `PendingRequestState` finished and queues an SMB2 CANCEL; it never frees the PDU. libsmb2 may be sending it or receiving its reply (`smb2->pdu`) at that moment. The server answers the request with `STATUS_CANCELLED`; a request not sent yet cannot be cancelled and is completed with `STATUS_NOTIFY_CLEANUP` when the directory handle closes (or by libsmb2 with `SMB2_STATUS_SHUTDOWN` on destroy). Either way, the callback then only releases the retained state.
- SMB2 CANCEL (`Bridge.queueCancel`) names a request by the MessageId that `smb2_queue_pdu` assigns, so read it with `smb2_get_pdu_message_id` right after queueing. libsmb2 only finds requests that have been sent and not answered yet, and the server never replies to the CANCEL itself: the request completes with `STATUS_CANCELLED`, or normally if it finished first. Always pass a callback, even a no-op one: `smb2_destroy_context` calls the callbacks of queued PDUs without checking for `NULL`.
- A blocking lock waits on the server and holds the context queue while it does. `Bridge.lock` withdraws it with a `Bridge.RequestCancellation` driven by `serviceUntilFinished`: when the task is cancelled (`CancellationError`), when the context is marked closing (`SMBError.connectionClosed`), or when the command timeout expires (`STATUS_IO_TIMEOUT`). Its libsmb2 `timeout` is cleared, because libsmb2 would only drop the request locally and the server could grant it later. `Bridge.shutdown`, `teardownInBackground`, and `destroyContext` mark the context closing before they enqueue, so disconnecting never waits behind a blocking lock. If the server does not answer within `RequestCancellation.gracePeriodNanoseconds`, the wait fails and the context is destroyed; Samba always answers, so tests cannot exercise that path.
- Notify PDUs have their libsmb2 `timeout` cleared after creation: they legitimately wait until something changes, and the connection's command timeout would otherwise fail an idle watcher with `STATUS_IO_TIMEOUT`.
- `Bridge.Compound` (`Bridge-Compound.swift`) is how to send what libsmb2's high-level functions cannot express: it opens an item with the raw commands, adds requests that act on it, and closes it, in one round trip. Each request returns an `Answer`, read once the compound has finished. A compound that only asks goes through `Bridge.ask`, so it overlaps its neighbours; one that changes something runs alone, with `perform` and `run()`. Do not write another set of callbacks for a new compound: add the request it lacks to `Compound`.
- A call that returns leaves nothing open on the server that the caller did not ask to keep open: another connection may rename or delete the item right away. So an item is closed inside its compound, never in the background afterwards. The specification lets a server fail a request of a compound with the error of the one before it (MS-SMB2 3.3.5.2.7.2; Samba does it only after a failed open), which would keep the item open, so `Compound.close()` sends another close when its own fails (`CompoundTests`).
- `loadFile` (`SMBClient+LoadFile.swift`) reads without keeping the file open: each block is a compound that opens, reads and closes (`Bridge.readPart`), so a file of one block takes one round trip, and a longer one never waits for an open or a close. Every part comes with the size and dates of the file (`Bridge.FileVersion`); parts that differ, a failure, a link left to the client, or more than 32 blocks send it back to an open file. With a cache attached it always opens the file, since the cache must learn its version.
- Replies to `Compound.query` are decoded in Swift, through `ReplyReader`, which checks every offset and length against the end of the reply. libsmb2 fails the whole connection when it cannot decode a reply, and some of its decoders reject what servers send: `FileFsAttributeInformation` under 20 bytes, so a filesystem name of up to three characters ("FAT", "UDF"; Samba's `fstype` sets it) would close the client. The compound therefore rewrites `info_type`/`file_info_class` of the created PDU, which libsmb2 only uses to pick the reply's decoder, to `FileStandardInformation` (it accepts any length), and reads the received bytes through `Bridge.Context.withReceivedOutputBuffer`. A merge from upstream that changes how `smb2->in` holds a reply (header, fixed part, variable part, from `header_iov`) must be checked against it.
- Files are opened by `Bridge.open` (`Bridge-Open.swift`) with the raw CREATE, never with `smb2_open`, which always shares the file for reading and writing and nothing else. The handle is still libsmb2's (`smb2_fh_from_file_id`), so its reads, writes and close work; its `end_of_file` stays 0, so never seek with `SEEK_END` through libsmb2 (`Bridge.seek` stats the file). A server that leaves links to the client answers `STATUS_STOPPED_ON_SYMLINK`, which `openFollowingLinks` follows as libsmb2 did, with the same oplock or lease; no other operation follows them. The `links` share of the test server (`follow symlinks = no`) answers that way. Samba leaves the stream out of the unparsed length when the link is the last component.
- A file opened on a named stream, or with `SMBFile.Sharing.delete`, is not `isCacheable` (`SMBFile+Cache.swift`): the cache is about the contents of the file at a path, which the first is not, and which the second can stop being without the connection learning. It still registers with the attachment, and every change through it invalidates the path.
- A client made with `fork(at:)` reads a snapshot: its context has the time of it (`Bridge.Context.snapshot`), which `Compound.open` sends with every open. libsmb2's own functions know nothing of it and would act on the share as it is now, so on such a context each of them that takes a path must be preceded by `context.requireWritable(operation:)`, which throws `snapshotCannotChange`, and `Compound.open` does the same for anything but reading. Samba lets a snapshot of `shadow_copy2` be opened for writing, so the server is no protection. A new operation that changes the share goes into the list of `SMBSnapshotIntegrationTests.changes`, and one that reads goes through a compound.
- Security descriptors (`Bridge-Security.swift`) are encoded and decoded in Swift. libsmb2's structures lose the control flags about inheritance and get the type of `ACCESS_DENIED_CALLBACK` wrong (`0x10` instead of `0x0A`). A list that is read and set back must stay the same: an entry of a kind SwiftSMB does not know keeps its bytes. `Compound.set` sends data already encoded, through libsmb2's passthrough mode, which is on only while that request is built.
- An open can ask for more with `CreateContext`s, encoded and decoded in `Bridge-Compound.swift`: add the ones SwiftSMB needs to `CreateContext.Name`, and read the server's in the answer of `Compound.open(_:)`.
- A compound can also be about a file that is open already (`Compound(context:operation:file:)`). `Compound.control` sends a control code: libsmb2 does not copy its input, so the compound keeps it until every reply has arrived. A reply that was cut says so in `ReplyReader.isPartial`, and is an error unless the request accepts it.
- `accessRights` asks with an `MxAc` context in an open that only reads attributes, never by opening with `MAXIMUM_ALLOWED`: that open fails when it conflicts with the sharing mode of another, and breaks its leases. Windows computes the answer from the access-control list of the item alone (MS-SMB2, Appendix A); libsmb2 drops the rights the share itself gives, which come with the tree connect.
- `Bridge.statVFS` (`Bridge-FilesystemStat.swift`) does not use `smb2_statvfs`, which leaves the name length, flags and volume at 0 and reports the user's available blocks as the free ones. It queries `FULL_SIZE`, required, first, then `ATTRIBUTE` and `VOLUME`, optional. SMB has no file counts, so `SMBFilesystemStat` has none either.
- Oplock and lease breaks: `Bridge.createContext` installs one break callback per context (`installOpLockBreakCallback`), found again through `smb2_set_opaque` because libsmb2's break callback carries no callback data. The callback runs on the context queue while libsmb2 services the context, so the `Context.opLockBreakHandler` it calls must return quickly and must not service the context. The connection's `SMBOpLockBreakRouter` routes a break to the file it names: a lease by its key, a classic oplock by its file ID.
- Never let libsmb2 acknowledge a lease break: its automatic acknowledgement copies the notification's `ACK_REQUIRED` flag into the reserved Flags field, Samba refuses it, and the conflicting open waits for the server's 35-second break timeout. The callback always answers `SMB2_LEASE_STATE_NO_AUTO_ACK` and queues SwiftSMB's own acknowledgement (Flags 0) when nobody waits to acknowledge it. Breaks that do not require an acknowledgement get none. Classic oplock breaks are acknowledged by libsmb2, with the level the server asked for.
- libsmb2 only sees a break while something services the context. While a file's `opLockBreaks` is iterated, the router services an otherwise idle connection every 50 ms with `Bridge.serviceEvents`, like a notification watcher. Without a listener, breaks are only seen during other operations on the connection. Tests that wait for another task must not block the owner connection meanwhile: awaiting `Task.value` does not respond to cancellation.
- libsmb2 keeps the last NT status and error string on the context until another failure overwrites them, and `SMBError.fromBridge` prefers that NT status over the one an operation reports. `Bridge.perform(context:_:)` clears both before each operation; keep that so errors are never reported with an earlier operation's status.
- Keep notify response decoding defensive. Do not call the recursive C `smb2_decode_filenotifychangeinformation` helper from public watcher paths unless it has been audited for malformed server data; the Swift decoder currently validates entry bounds, monotonic offsets, and an entry-count cap.
- Share enumeration calls `smb2_share_enum_async` rather than `smb2_share_enum_sync`: only the callback carries the server's `WERROR`, as a positive status where libsmb2's own failures are negative errno values, and the sync wrapper reduces it to an error string. `Bridge.shareEnumError` maps `ERROR_ACCESS_DENIED` to `SMBStatus.accessDenied`, which is what Windows answers a `.full` (`SHARE_INFO_2`) request from a non-administrator with; Samba answers it for everyone, so the test server cannot exercise that path. The `passwd` field of `SHARE_INFO_2` is never exposed.
- Retry `poll` on `EINTR` in Swift-owned service loops.

## Windows

- The Windows CI job builds and runs the unit tests. The integration tests need the Docker Samba server, which the
  Windows runner does not have.
- File names cannot contain `?`, `:`, `*` and the other characters Windows forbids (`Extensions/OptionalString.swift` used
  to be `String?.swift`, which made the repository impossible to check out there), and two names must not differ only
  in case.
- `Sources/libsmb2/include/windows-config.h` is the Windows `config.h`, chosen by the selector for `_WIN32`. It sits in
  SwiftSMB's glue, not in the fork where the Linux and Apple ones are; move it there, with a `MODS.md` entry, when the
  fork is next changed. It defines `_WINDOWS` (libsmb2's own Windows switch, which Swift's clang does not define, and
  which the Swift importer needs too, so it is not only on the command line), and `O_SYNC` and `O_DIRECTORY`, which
  the CRT lacks: without `O_DIRECTORY`, `smb2_notify_change_async` would open its directory as a file.
  `Package.swift` adds the `NEED_*` macros that select `lib/compat.c`'s replacements and links `ws2_32` and `bcrypt`.
- libsmb2 does not call `WSAStartup`; `Bridge.installNetworking` does, once, before the first context.
- `smb2_random_bytes` uses `arc4random_buf` (`HAVE_ARC4RANDOM_BUF` in the Windows config), which
  `Sources/libsmb2/windows_compat.c` provides over `BCryptGenRandom`. Without it libsmb2 would fall back to `rand()`.
- Waiting on the connection goes through `Bridge.waitForConnectionEvents` (`WSAPoll` on Windows). Do not call `poll`
  elsewhere.
- Foundation's `POSIXErrorCode` lacks `ETIMEDOUT`, `ENOTCONN` and `EOVERFLOW` on Windows: use the C constants. Qualify `UUID` as `Foundation.UUID` in files that import `SMB2`, whose headers pull in `<windows.h>`.
- Windows timers and `DispatchTime` read different clocks, so timing tests on a `Thread.sleep` need a small tolerance.

## Public API

- The API follows SwiftSFTP's: `SMBClient: SMBClientProtocol` and `SMBFile: SMBFileProtocol`, with its method names and labels (`openFile(_:path:)`, `createDirectory(path:makePath:)`, `rename(from:to:)`, `delete(path:)`, `close()`, `closed`, `upload(from:to:...)`). Keep the two aligned when adding an operation both protocols have. There is no `SMB` namespace, and no swarm.
- Every public top-level type has the `SMB` prefix, because clients import SwiftSMB and SwiftSFTP together and SwiftSFTP has unprefixed types of the same names. The only exceptions are the typealiases `FileOffset` and `FileSize`, which both modules define as `UInt64`, so they are not ambiguous. Use them, never a bare `UInt64` or another integer type, for every offset and byte count, public or internal: positions, file and block sizes, `upTo`, bytes written, byte budgets. `Int` stays where `Data` or Foundation needs it (indices, `count`, `prefix`), converted right there, and in the bridge's in-memory counts; clamp with `Int(clamping:)`, because `Int` has 32 bits on some watches. C types and the signed offset of `smb2_lseek` stay inside the bridge. Things that are not byte counts (timeouts, ports, numbers of blocks or files, identifiers, `SMBDirectory.tell()`) keep their own types.
- Keep the public top-level types few: the handles, the protocols, the errors, and the values that stand on their own (`SMBStat`, `SMBShare`, `SMBConfiguration`…). A type that only makes sense with another is nested in it, without the prefix: `SMBFile.OpenFlags`, `SMBStat.Timestamp`, `SMBDirectory.Entry`, `SMBClient.TransferProgress`. `SMBCache` is the namespace of the types a cache and its storage exchange, because a protocol cannot hold nested types.
- Names, labels, and core semantics follow SwiftSFTP 4.0: `stat(path:)` returns `SMBStat?` (`nil` on missing, with `statFile(path:)` / `statDirectory(path:)`), `SMBFile.read`/`readAll`/`pread` return `Data?` (`nil` at EOF, `upTo == 0` traps via `precondition`), `listDirectory(path:recursive:)` excludes `.` and `..`, `delete(path:)` is a no-op on missing paths, `createDirectory(path:makePath:)` succeeds on existing directories and throws `SMBFileTransferErrors.remotePathIsAFile` on files, and timeouts use `TimeInterval` (`.infinity` or `nil` for none). Failures follow the three-tier model: runtime failures throw `SMBError`/`SMBFileTransferErrors`/`CancellationError`; using closed clients/files/directories triggers `SMBMisuseError` (`assertionFailure` in Debug, thrown in Release, gated by internal `@TaskLocal SMBMisuseScope.assertsOnMisuse` for tests and background loops); impossible arguments (`blockSize <= 0`, `bufferSize <= 0`, `upTo == 0`, invalid timeouts, non-file URLs) trap via `precondition`. `seek` remains `async` with unsigned `FileOffset`.
- A public operation of `SMBClient` or `SMBFile` goes into the protocol too, unless it returns a type only SwiftSMB can create (`SMBDirectory`, `SMBNotifyWatcher`, `SMBFile.OpLock.BreakSequence`). Protocol requirements have no default arguments: shorter forms are overloads in the protocol's extension, and must not have the requirement's exact labels or they would call themselves. `SMBClientProtocolTests` implements both protocols without `@testable`.
- `SMBClient`, `SMBFile`, `SMBDirectory`, and `SMBNotifyWatcher` are the handles. `SMBClient.init` connects, so a client that exists is connected. Negotiated session properties (`negotiatedDialect`, `serverGUID`, `sessionID`, `maxReadSize`, `maxWriteSize`, `acceptedReadBlockSize`, `acceptedWriteBlockSize`) are read once during `init` and exposed synchronously.
- Use Swift strict concurrency checking. Public handle types should conform to `Sendable`; protect mutable/internal state with `Mutex`/`NSLock`-backed wrappers such as `Protected` and `ProtectedHandle` under `Sources/SwiftSMB/PublicAPI/Util`.
- All public operations that reach the server are `async`. Pure value operations (`SMBURL(_:)`, validation, value types) stay synchronous. Long loops (`SMBFile.read`/`write`, transfers, recursive `delete`) call `Task.checkCancellation()` between steps.
- Prefer friendly API behavior when it is unambiguous. For example, clamp requested transfer block sizes to the server maximum and expose `acceptedReadBlockSize` / `acceptedWriteBlockSize` synchronously.
- Keep credentials out of `SMBConfiguration`; pass them to connection/listing entry points.
- `SMBClient` keeps the `Credentials` it was opened with in a private property, only so `fork()` can authenticate a new connection (libsmb2 keeps the password in the context for the connection's lifetime anyway). Never expose them.
- `SMBClient.fork()` reconnects to the same server and share with the same configuration, except for the values in effect on the original: `blockSize` becomes the larger of `acceptedReadBlockSize` and `acceptedWriteBlockSize` (each direction clamps it to its server maximum again, so the fork uses the same blocks), and `timeout` follows the command timeout the user chose, which `SMBClient.timeout` may have changed (`SMBCommandTimeout.chosenByUser`): a timeout the keep-alive imposed is not inherited, because it is also the connect window of the new connection (1–2 s instead of the default), and the fork has no keep-alive. The dialect and the other negotiation options are negotiated again from the configured preferences, not pinned to what the original negotiated.
- Do not expose password-file APIs publicly.
- Add DocC comments to public API at Apple documentation quality. Private and internal members may use concise one-line comments where useful. `SMBStatus` does not need exhaustive DocC.
- Public share names and share-relative paths are validated through `SMBPathValidation.swift` using PathWorks. Leading `/` is normalized away for paths; the share root is accepted only when the operation explicitly allows it.
- File convenience methods are named `loadFile(path:)` and `dumpToFile(_:path:)`; avoid reintroducing the older `readFile`/`writeFile` names.
- `SMBFile.pread(upTo:at:blockSize:)` reads through the raw `smb2_cmd_read_async` (`Bridge.read(context:file:count:offset:)`), which never touches the handle's current offset, unlike `smb2_pread_async`. Keep it that way: concurrent positional reads on one handle (as `SwiftSMBAVFoundation` and `SwiftSMBEXIFKit` do) rely on it. `upTo` is required (> 0) so a positional read is never unbounded.
- `SMBFile.pwrite(_:at:blockSize:)` is its counterpart through `smb2_cmd_write_async` (`Bridge.write(context:file:data:offset:)`), and ignores `.append`.
- Blocks default to 2 MiB (`SMBClient.defaultBlockSize`), for transfers and `SMBFile` alike. Anything longer than one block goes through `withOrderedBlocks` (`Util/BlockWindow.swift`): each block is a child task, up to 16 MiB or 32 blocks are in flight, results are consumed in order, and the window narrows when blocks take over a second, so a cancellation never waits long. A new consumer must not produce blocks faster than it consumes them; the window does that. `SMBFile.read`/`write` of a single block stay one step on the context queue, so concurrent ones take distinct ranges. `SMBFile.write` (and so `dumpToFile`) sends one block at a time, so a failed write leaves a prefix; only `pwrite` sends several.
- Uploads with `atomic: false` keep one block in flight (`keepsPrefix`): blocks in flight together can land in any order, and an interrupted upload would leave a hole that the file's size, which `resume` relies on, does not show.
- `rename(from:to:overwrite:)`: `smb2_rename` always sends `ReplaceIfExists = 0`, so `overwrite: true` goes through `Bridge.renameReplacing` (`Bridge-Rename.swift`), the same open/set/close compound with the raw commands and `ReplaceIfExists = 1`. It is only the server's own replacement, in one step for other clients, and never falls back to anything else: a refusal (Samba: `STATUS_ACCESS_DENIED` for a directory or a file open in any client, even one opened with delete sharing) is thrown. Atomic uploads (`commitAtomicUpload`) use it, and move the old file to a backup first only after such a refusal (`SMBError.isRefusalToReplace`), never after a lost connection or a timeout, when the rename may have happened. The backup path leaves the destination missing for a moment, asks the server (not the cache) what is there, and refuses a directory. A client polling the destination with `stat` can itself cause the refusal, because the file is open while it runs.
- `copyFile` (`SMBClient+Conveniences.swift`) drives a `Bridge.ServerSideCopy` one COPYCHUNK request at a time (`beginServerSideCopy`, `copyNextChunks`, `finishServerSideCopy`, `abandonServerSideCopy`), each its own `Bridge.perform`, so the progress closure (`SMBClient.TransferProgress`, like the transfers) can `await` between requests; `copyRemoteFile` in `SMBClient+Transfers.swift` holds the loop and reuses `ProgressTracker`. The first request is as large as the maximum write size; a server that rejects it advertises its own limits, which the next step adopts once. Whether the destination exists is asked of the server with `Bridge.fileStatistics`, never of the cache, whose answer may be stale (`copyDestinationExists`); a missing one is opened with `Bridge.CopyDestination.createNew` (`FILE_CREATE`) and an existing one with `.replaceExisting` (`FILE_OVERWRITE`, which cannot create an orphan). If it appears or disappears between the check and the open, the open fails (`OBJECT_NAME_COLLISION`, which with `overwrite: false` becomes `SMBFileTransferErrors.remoteFileAlreadyExists(path:)`, or not found) and `copyRemoteFile` checks again, up to three times; the cache is told about the change by hand: a failure reports the destination as removed only if this copy opened it with `.createNew` (`createdDestination`), never when the open itself failed, since the file there is then someone else's. A copy that creates its destination (`.createNew`) removes it on failure, cancellation, or when the closure returns `false`; one that replaces an existing file leaves what it wrote, and refuses a destination that is the source because truncating it would empty the file (`isSameFile`: byte-equal paths, else the inodes read with `Bridge.fileStatistics`; with an inode of `0`, paths whose `CachePath.equivalenceKey` differs are different files, and paths that differ only in case or normalization are different files only when they share a byte-equal directory whose listing has an entry spelled exactly like each name (`directoryListsBothSpellings`: a case-sensitive share); a failing `stat` of the source or listing throws). Closing the source never fails a finished copy (`_finishServerSideCopy` ignores it), and the loop ends at `fileSize`, not at an empty step, so a cancellation after the last request keeps a complete copy; `copyFile` checks for cancellation before anything reaches the server. The steps are separate `perform`s, so a `close()` between them leaves the partial destination (nothing can unlink it); that is documented, not prevented. An existing destination throws `SMBFileTransferErrors.remoteFileAlreadyExists(path:)`, and a directory source or destination throws `SMBFileTransferErrors.remotePathIsADirectory(path:)`. The bridge tests drive the same four steps (`copyOnServer` in `FileTests.swift`).
- Directory conveniences include idempotent/recursive `createDirectory(path:makePath:)`, recursive `delete(path:)` (no-op on missing), `listDirectory(path:recursive:)` (excluding `.` and `..`), and `stat`/`statFile`/`statDirectory`.
- File transfers (`upload`/`download`) support cancellation/progress and may create temporary remote paths for atomic uploads. They overlap local disk I/O with the network transfer using small queue-confined helpers in `SMBClient+Transfers.swift`; keep local disk work off the caller thread but do not reintroduce a general producer/consumer pipe. The helpers resume awaiting callers from their queue instead of blocking them. Task cancellation is checked between blocks and throws `CancellationError`; returning `false` from the progress closure throws `SMBFileTransferErrors.transferCancelled`, with the same cleanup. A destination that exists is refused unless `overwrite` or `resume` is `true`, checked before the transfer and again when the file is created or renamed into place (`TransferMode`). `resume` starts at the destination's current size, which an upload asks of the server, never of the cache.
- `compareFiles` (`SMBClient+CompareFiles.swift`) mirrors SwiftSFTP's `compareFiles` (block grid, `SMBClient.FileCompareScan` order, coverage stop); keep the two aligned. SMB reads are positional (`pread(upTo:at:)`), so there is no read-ahead limit to pass. Local blocks are read on the comparison's own serial queue.
- Stream transfers (`upload(from: InputStream, …)`/`download(…, to: OutputStream)`) share the upload pipeline and transfer engine with the file transfers through the `UploadBlockReader`/`DownloadBlockWriter` protocols. The caller owns the stream: the methods open it if needed but never close it, touch it only on its worker's serial queue, never read past `length`, and wait for pending read-ahead or writes before returning. `Stream` isn't `Sendable`, so both methods are `nonisolated(nonsending)`, which lets actors pass streams they own; wrap the stream in its `@unchecked Sendable` worker before handing anything to the other async helpers, which run off the caller's actor.
- Public notifications are an `AsyncSequence`: `SMBClient.watchDirectory(...)` is `async` and returns an already-armed `SMBNotifyWatcher` whose elements are `[SMBNotifyWatcher.Change]` batches. The notification loop runs in a `Task` that hops to the context queue. The iterator retains its watcher so ARC cannot cancel it mid-iteration. Cancellation (`cancel()`, cancelling the iterating task, disconnect, or deinit) is idempotent and ends iteration normally; errors end it by throwing.
- `watchDirectory` returns only after the server has registered the first notify request: `armRequest` only queues it, so an echo round trip on the same connection follows (requests on a connection are sent and processed in order). Tests and clients rely on that instead of sleeps or timing assumptions.
- Metadata (`Bridge-Stat.swift`) and directory entries (`Bridge-Directory.swift`) are decoded in Swift: `smb2_stat_64` and `smb2dirent` cut dates to the microsecond, and servers keep tenths of one (`Bridge.FileTime`). Both must keep the same digits, or a cache takes the stat of a file for another version than the one in its listing. `Bridge.NodeType(attributes:reparseTag:)` is libsmb2's `smb2_set_stat_type`. `SMBStat` exposes `SMBStat.Timestamp` values (`seconds: Int64`, `nanoseconds: UInt64`, `date: Date`).
- Directories are listed by `Bridge.openDir` and the functions after it, never with `smb2_opendir`, which returns nothing before it has read the whole directory. The first round trip opens the directory and reads two short pages; longer pages follow as entries are asked for. `DirectoryHandle` keeps every entry read, so moving back asks nothing, and the directory stays open on the server until the handle is closed. `listDirectory` first tries `Bridge.listDir`, which opens, reads the two pages and closes in one round trip, enough for some thousand entries, and otherwise starts over with a handle.
- The answers of a compound come in one reply, and libsmb2 drops the connection when a reply is longer than the largest read or write the server accepts, plus 64 KiB (`smb2_recv_pdu_cap`). On SMB 2.0.2 that is 128 KiB for everything: give queries that can return much the length of `Context.maximumQueryLength(count:credits:)`. The test server accepts SMB 2.0.2 to check this.
- Do not write a `debugDescription`: Swift's own is enough. `SMBCredentials` has none either, and no `description`, so its text shows the password: never log or interpolate one. This is intentional. A `description` is provided for values with a text form of their own (`SMBError`, `SMBFileTransferErrors`, `SMBMisuseError`, `SMBStatus`, `SMBLocation`, `SMBSecurityDescriptor.SID`, `SMBClient.LibraryVersion`).
- `SMBClient+Transfers.swift`'s private helpers are file-scope free functions taking `on connection: SMBClient` as their first argument, while `SMBClient+Conveniences.swift`'s private helpers are `private extension SMBClient` methods. Both styles are intentional — don't "fix" one file to match the other.
- `SMBConfiguration.Dialect` is the single concrete SMB dialect `enum` (`.smb2_02`…`.smb3_11`, raw value `UInt16`, `CaseIterable`, `Comparable`, `Codable`, `isSMB2`, `isSMB3`, `description`), used both by `SMBClient.negotiatedDialect` and by `SMBConfiguration.DialectPreference` (`.any`, `.atLeast(Dialect)`, `.exact(Dialect)`). It has no unknown case on purpose: libsmb2 refuses a dialect it did not offer, and it offers only these. `.atLeast(.smb2_10)` and `.atLeast(.smb3_02)` negotiate via the enclosing family (`ANY` / `ANY3`), so the server can still pick a lower dialect. `Bridge._connectShare(dialectRequirement:)`, used by both `SMBClient.init` and `SMBClient.listShares`, enforces `.atLeast` and `.exact`: that case (which it disconnects) and a negotiation refused with `STATUS_NOT_SUPPORTED` both throw `.posix(EPROTONOSUPPORT)`, built by `Bridge.unsupportedDialectError`. `.any` keeps the server's own `STATUS_NOT_SUPPORTED`.
- The keep-alive (`KeepAlive.swift`, `SMBClient+KeepAlive.swift`) is deliberately not in `SMBConfiguration`, so it can be started and stopped on an open connection. Its task is `Task.detached(priority: .utility)` (no task-locals or priority from the caller), holds the connection only through a weak reference, and is cancelled by `stopKeepAlive()`, `close()` (through `takeContextAndNotifyWatchers`) and `deinit`; `deinit` only runs if the user's `onProblem` callback does not capture the connection strongly (the registry holds the callback), which is why the guide's example captures it `weak`. `SMBConnectionOperations.lastActivity` is stamped when a tracked `withOperation` is admitted and when it finishes (`DispatchTime` uptime, because `ContinuousClock` needs macOS 13); the keep-alive's own echo uses `withOperation(trackingActivity: false)` so it does not postpone itself.
  - `smb2_echo` is synchronous: with a command timeout of `0` it holds the context queue until TCP gives up, and a `close()` from the callback would wait behind it. So while a keep-alive runs, a connection whose command timeout is `0` gets `ceil(SMBKeepAlive.Configuration.timeout)` seconds (libsmb2 counts whole seconds with `time(NULL)`; `SMBKeepAliveEngine.imposedTimeoutSeconds`). `SMBCommandTimeout` (in `SMBClient.protectedCommandTimeout`, initialised from `SMBConfiguration.libsmb2TimeoutSeconds(for: configuration.timeout)`, which is what `SMBClient.configure` applied) records the timeout in force and whether the keep-alive imposed it. Only an explicit `stopKeepAlive()` restores `0` (`stopKeepAlive(restoringTimeout: true)`), also after a problem already ended the run; replacing imposes the new start's own. A run that ends by itself (`finishKeepAlive`: after `.noResponse`/`.failed`, or because the connection is draining or closed) keeps the imposed timeout, because the connection is most likely broken and a `close()` must not run with `0`. Teardown (`takeContextAndNotifyWatchers`, used by `close()`, `closeGracefully()` and `deinit`) calls `stopKeepAlive(restoringTimeout: false)`, so nothing is enqueued and the shutdown keeps the timeout. Setting `SMBClient.timeout` makes the value the user's, never restored (an explicit `.infinity` removes the protection; a later start imposes again); a timeout already above `0` is never touched. Every change goes through `Bridge.setTimeout(context:seconds:)`'s closure form, which reads the Swift value on the queue, so concurrent synchronous start/stop calls leave the context with the latest value. `fork()` reads `chosenByUser`, so it does not inherit an imposed timeout. The side effects (every command on the connection is bounded by it, and a blocking `SMBFile.lock` waits at most that long, because `Bridge.lock` uses `context.commandTimeoutSeconds` as its deadline) are documented in `startKeepAlive`, `SMBKeepAlive.Configuration.timeout`, `SMBFile.lock`, and the `Connections.md` and `FileAndDirectoryHandles.md` articles of the DocC catalog.
  - The deadline is enforced in Swift by `SMBKeepAliveEchoRace` (echo task, timer task and cancellation, one continuation resolved once), never with a task group: an echo waiting on the context queue cannot be cancelled. The deadline is `min(configured, command timeout)` when the command timeout is not zero, read from the Swift copy, never through the queue. The echo is stamped on the queue (`Bridge.echo(context:onStart:onFinish:)` calls `started` before `smb2_echo` and `finished` with its error right after), so time spent behind other operations and the time the awaiting task takes to resume on a saturated cooperative pool are not counted. `finished` resolves the race there and then; the round trip is finish − start, and the outcome is decided by the stamps, taken under the race's lock, not by scheduling: a finish more than the deadline after the start is `.noResponse`, and the timer task only resolves once more than the deadline has passed since the start stamp (it sleeps again otherwise), so `.answered` always has a round trip within the deadline. There is no deadline for an echo that has not started: the keep-alive only sends one when no operation is running, so normally nothing is ahead of it, and with the command timeout in force nothing holds the queue for long; cancellation (stop, replace, disconnect) still resolves it. If the race is already cancelled when it installs its continuation, it starts neither the echo nor the timer; a timer created after the race resolved is cancelled at once, and resolving always cancels a stored timer. libsmb2's own `STATUS_IO_TIMEOUT`/`ETIMEDOUT` maps to `.noResponse`.
  - A `.noResponse` is inconclusive, and not reported, when another operation was admitted while the echo ran (`lastActivity` changed since the snapshot that decided to send it, or `activeCount > 0`): that operation meets the failure itself, and the run loops, waiting for the next idle interval. This is the simplest rule that keeps a busy connection from producing false reports without timing the queue.
  - `startKeepAlive` checks `closed` and `phase == .accepting` under the registry lock, and `takeContextAndNotifyWatchers` closes admission before `stopKeepAlive()` takes that lock, so a concurrent start is either refused or stopped by the disconnect. A replaced task is cancelled outside the lock. Lock order: keep-alive registry, then operations, context or command timeout; never the reverse.
  - `SMBKeepAliveEngine.run` takes closures instead of a connection, which is how `KeepAliveEngineTests` drives it. `stopKeepAlive()` bumps a generation counter, and callbacks are only started while their generation is current; a callback already past that check when the keep-alive is stopped or replaced can still run once (closing that window would need a lock held across an `await`). `SMBKeepAliveEngine.report` runs the callback in a `Task.detached` and awaits its value: stop/start/disconnect from inside the callback cancel the keep-alive's task, which must not cancel the callback (its `Task.sleep`, transfers and locks would throw `CancellationError`); the loop sees the cancellation once the callback returns. `isKeepAliveRunning` stays `true` during the callback of a problem that ends the run, since `finishKeepAlive` clears the registry after the callback.

## Block-Level Cache

- The cache (`PublicAPI/Cache`, guide in `Sources/SwiftSMB/SwiftSMB.docc/Articles/BlockLevelCache.md`) mirrors SwiftSFTP's (`Sources/SwiftSFTP/Layer 1/Cache` in the sibling repository); keep the two aligned. SMB drops what has no SMB counterpart: `followLink`, recursive listings, the shell agent and `hashOnServer`, symlink deduplication, and `minimumHitLength` (SMB reads are positional, so there is no read-ahead to protect).
- A cache never makes an operation fail: on any doubt the connection reads from the server or reports an invalidation.
- While a cache is attached, every readable open fstats the file (the ReferenceCache needs its version and size; libsmb2's handle keeps no times), and closing a written file stats it first. Samba refuses fstat on write-only handles, so that final stat goes by the file's current registry path. With no cache attached there is no extra round trip.
- `OpenFileRegistry` matches renames and deletes byte by byte, but counts changes (and relates changes to renames) across paths that differ only in case or Unicode normalization.
- `SMBReferenceCache` has no `close()`, like SwiftSFTP's: releasing it leaves its bytes in the storage, `removeAll()` drops them and keeps the cache working, and checks fail once the caller closes the control connection.
- `ReferenceCache` keys paths per `PathMatching` (`.exact` by default), but every change drops all spellings that may name the same entry (equivalence key: case-folded and NFC). Lookups use `PathIndex` subtrees; never add a scan over every tracked file. `samplePlan` must stay proportional to the cached blocks, not the file's block grid.
- `didRename` with identical `from` and `to` is a real change: Samba allows case-only renames and respells the stored name, so it drops metadata around the path (blocks are kept).
- Samba refuses to rename or delete open files (SHARING_VIOLATION), so the orderings that need it are covered only by the simulation in `Tests/SwiftSMBUnitTests/PublicAPI/Cache`. Fuzz and simulation runs honour `SWIFTSMB_CACHE_FUZZ_SEED`, `_SCALE` and `_LOG_LINES`. For a long run (`_SCALE`), build them optimized, about four times as fast: `swift test -c release -Xswiftc -enable-testing --traits EXIFKit --filter 'Fuzz|Simulation'`. Checks made after every step go through `CheckedState`, which only saves working out again what did not change: keep new ones as cheap, as they run hundreds of thousands of times.

## AVFoundation Integration

- `SwiftSMBAVFoundation` is a separate product so the core `SwiftSMB` target never links AVFoundation. Every file is
  wrapped in `#if canImport(AVFoundation) && !os(watchOS)` (`AVAssetResourceLoader` doesn't exist on watchOS), so the
  module builds empty on watchOS, Linux, and Android. Its public API needs `UTType`, hence the
  `@available(macOS 11, iOS 14, tvOS 14, macCatalyst 14, visionOS 1, *)` annotations.
- The module uses only the public `SwiftSMB` API. Add a public primitive to `SwiftSMB` (as was done for
  `SMBFile.pread(upTo:at:blockSize:)`) rather than reaching into `Bridge`.
- `makeAsset` returns an `SMBMediaAsset` with a unique `swiftsmb-media://` URL that ends in the file name. The asset
  retains its `MediaResourceLoader`, because `AVAssetResourceLoader` holds its delegate weakly, and the loader retains the
  user's `SMBClient`.
- `MediaResourceLoader` opens one read-only `SMBFile` lazily (shared by all requests through the `MediaSource` actor)
  and serves each loading request in its own task with positional reads, so concurrent requests never race on the
  handle offset. It touches `AVAssetResourceLoadingRequest` only on its dedicated delegate queue, skips requests that
  are already cancelled or finished, and never finishes a request it was told to cancel.
- AVFoundation never cancels the loading requests of an asset it releases, not even after `replaceCurrentItem(with:
  nil)`. The serving tasks therefore capture a `RequestServer` value and never the loader: releasing the asset releases
  the loader, whose `deinit` cancels them. A task that retained the loader would keep reading the rest of its range
  (for `AVPlayer`, often the whole file) with the file open and the connection busy. The teardown test stalls the
  media connection behind a blocking byte-range lock held by another connection, so a request is reliably still in
  flight when the item is released.
- AVFoundation keeps only the code of the error a request finishes with and reads it as a POSIX errno (a plain
  `SMBError` would arrive as its enum case index), so failures are finished with `NSPOSIXErrorDomain` errors built from
  `SMBError.posixCode`.

## EXIFKit Integration

- `SwiftSMBEXIFKit` is a separate product so the core `SwiftSMB` target never links EXIFKit. It mirrors
  `SwiftSFTPEXIFKit` (in the sibling SwiftSFTP repository): keep the two APIs aligned, apart from the SFTP-only `synchronizesWithFsync` option (SMB FLUSH is always available). EXIFKit supports every
  platform SwiftSMB does, so the dependency has no platform condition.
- The EXIFKit dependency sits behind the `EXIFKit` package trait, disabled by default, so consumers of the core
  products never resolve or fetch EXIFKit. Every `SwiftSMBEXIFKit` source and EXIFKit test is wrapped in
  `#if canImport(EXIFKit)`, so without the trait the module and those tests compile empty. Pass `--traits EXIFKit` to
  `swift build`/`swift test` to build and run them; CI does.
- `Exports.swift` re-exports EXIFKit, because every public API takes or returns its types.
- Like `SwiftSMBAVFoundation`, the module uses only the public `SwiftSMB` API; `SMBFile.pwrite(_:at:)` was added to
  `SwiftSMB` for it.
- `SMBFileHandleForEXIFKit` adapts an `SMBFile` to EXIFKit's `AbstractFileHandle` with positional reads and writes, so
  unlike the SFTP adapter it needs no serial queue: EXIFKit's concurrent reads share one handle safely. It never closes
  the handle, and checks the file size only after a short read, to tell `invalidRange` from `shortRead` without an
  extra round trip on the common path.
- The `SMBClient` edits write a temporary `.<name>.<random>.exifkit.tmp` file next to the destination and rename it
  over the destination with `rename(from:to:overwrite: true)`. When the server refuses to replace the destination
  (`refusesToReplace`, the public-API twin of `SMBError.isRefusalToReplace`: keep the two lists of statuses equal), the
  destination first moves to a `.exifkit.bak` sibling, which is moved back if the rename fails and removed afterwards.
  Both handles are closed
  before the rename, because a server may refuse to rename a file that is open, as the source is in an in-place edit.
- The public edits reject the same `SMBFile` as source and destination
  (`SMBFileHandleForEXIFKitError.sameSourceAndDestination`): EXIFKit compares adapter identities, and each call wraps
  the handles anew.

## Testing

- Unit tests (no server needed): `Tests/SwiftSMBUnitTests` covers value types, error cases, enum raw values, and context configuration. These always run, including in CI.
- Integration tests (need server): `Tests/SwiftSMBTests`, including the Bridge-level Samba tests, the Cookbook examples, and the public API integration suites. Tagged with `.integration`. Skip them by setting `SWIFTSMB_SKIP_INTEGRATION_TESTS=1`.
- Every integration suite also carries `.serverConcurrencyLimit` (`Tests/SwiftSMBTests/Utils/ServerConcurrencyLimit.swift`): at most 4 integration test cases run against the Samba container at once, because with unlimited parallelism the server falls behind (notifications miss their `withTimeout`, connections are closed mid-test) while the same tests pass alone. Give new integration suites the trait next to `.tags(.integration)`. `SWIFTSMB_INTEGRATION_PARALLELISM=N` changes the limit (`1` runs them one at a time).
- Run all tests: `swift test --traits EXIFKit`
- Run a subset: `swift test --filter 'ConnectionTests'`
- Notification-focused tests: `swift test --filter 'SMBNotify'`
- The test server is a Docker-based Samba container.
  - Check whether it is already running: `docker ps --filter ancestor=swiftsmb-test-server`
  - Start: `source TestServer/up.sh`
  - Stop: `source TestServer/down.sh`
  - Dockerfile with SAMBA configuration in `TestServer/Dockerfile`. Its `windows` share keeps what a Windows server does with each file (NT access-control lists, named streams, snapshots), and its `links` share leaves symbolic links to the client; the others do neither.
  - Port: localhost:44445 (mapped from container 445)
- If integration tests fail with connection refusals, check that the test server is running (`docker ps`).
- The push/PR workflow (`.github/workflows/ci.yml`: macOS, Linux, Windows and an Android build) runs only the unit tests: it sets `SWIFTSMB_SKIP_INTEGRATION_TESTS` and `SWIFTSMB_SKIP_FUZZ_TESTS`. It is skipped when every commit of the push is `docs:`, `style:` or has `[skip-ci]` at the start or the end of its subject (`.github/scripts/needs-ci.sh`), so use those only for commits that cannot break the build or the tests. The fuzz tests (`.fuzzing` in `ReferenceCacheFuzzSupport.swift`: the seed-driven randomized cache tests and the simulation suite) keep every core busy for minutes and starve the timing-sensitive tests (the keep-alive engine's) on the small runners; run them locally. Give new seed-driven tests the `.fuzzing` trait. `.github/workflows/integration.yml` is a manual run (`gh workflow run integration.yml`, optional `-f filter=...`) that builds `TestServer/`, starts it on port 44445 and runs the whole suite in the `swift:6.4-resolute` container on the host network.
- Integration tests that wait for asynchronous events use `withTimeout(seconds:_:)` from `Tests/SwiftSMBTests/Utils` rather than sleeps.
- AddressSanitizer (macOS): run `asan.sh`; extra arguments go to `swift test` (for example `zsh asan.sh --filter SMBNotify`). SwiftPM does not link the ASan runtime into the dynamic `libsmb2` product, so the script passes it to the linker. The Swift 6.4 toolchain reports a false `stack-buffer-overflow` (a 9-byte read in `_convertToAnyHashable`) when `#expect` compares an optional against an arithmetic expression, such as `#expect(optionalSize == 100 * 1024 * 1024)`; precompute the expected value in a constant instead. The exit tests of `ReferenceCacheExtremeValueTests` abort under it, whatever they check: run those without it.

## Dependency Updates

- `libsmb2` comes from our fork [RuiNelson/libsmb2-SwiftSMB](https://github.com/RuiNelson/libsmb2-SwiftSMB), the Git submodule `Vendored/libsmb2-SwiftSMB`, which tracks [sahlberg/libsmb2](https://github.com/sahlberg/libsmb2). `CLAUDE.md` has the policy, and the fork's `MODS.md` lists every change to upstream and how to merge upstream. In short:
  - The fork contains at least the latest stable upstream release (`libsmb2-X.Y.Z`), and upstream `master` when SwiftSMB needs something from it. Upstream is merged, never rebased, keeping our modifications.
  - Changes to libsmb2 (code, configuration, crypto) are made in the fork, each with its `MODS.md` entry in the same commit, and marked in the code with a `libsmb2-SwiftSMB (MODS.md Mx)` comment. Code added there must have an LGPL-2.1-compatible license, and improvements over upstream, third-party code included, are welcome.
  - Commit and push the fork first, then the submodule pointer in SwiftSMB, so the pointer never names a commit the fork's remote lacks.
- Name the libsmb2 release (or the upstream commit) in the commit message (for example `build(deps): update libsmb2 to 7.0.0`) and in the SwiftSMB release notes. Upstream also tags `libdcerpc-*` releases in the same repository, sometimes on the same commit, so check which release the fork contains with `git -C Vendored/libsmb2-SwiftSMB describe --tags --match 'libsmb2-*'`.
- The `libsmb2` target uses `path: "."` (like SwiftSFTP's libssh2 target): its sources are the fork's `lib/` plus `Sources/libsmb2/xcode_compat.c`, and everything SwiftPM needs on top of the fork lives in `Sources/libsmb2`:
  - `include/module.modulemap` defines module `SMB2` (and `SMB2.Internal`, `SMB2.Raw`, `SMB2.GCM`). Its `header` paths point into `../../../Vendored/libsmb2-SwiftSMB/include`.
  - `include/config.h` picks the fork's `include/linux/config.h` or `include/apple/config.h`. `Sources/libsmb2/include` is the first header search path, so it is the `config.h` that libsmb2's sources find.
  - The one-line forwarders (`libsmb2-private.h`, `slist.h`, `portable-endian.h`, `asprintf.h`, `smb2/smb2-errors.h`, `smb2/libsmb2-share-enum.h`) exist because the fork's `include/` must **not** be on the header search path: it contains upstream's own `module.modulemap`, which clang would load and report as `redefinition of module 'SMB2'`. Any header that `lib/*.c` or the module headers include by `<dir/name.h>` or from `include/` needs a forwarder.
  - `lib/bearssl/upstream` (BearSSL's own files) is excluded; the `lib/bearssl/bearssl_*.c` wrappers compile them. `lib/bearssl/upstream/inc` and `.../src` are on the header search path.
- After a merge from upstream, inspect the public C headers, especially `Vendored/libsmb2-SwiftSMB/include/smb2/libsmb2.h`, `.../libsmb2-share-enum.h`, and `.../libsmb2-raw.h`, for new APIs that should be wrapped by `Sources/SwiftSMB/Bridge` and exposed under `SMB`.
- Do not expose every upstream addition automatically. Prefer APIs that fit SwiftSMB's client-file-management scope. Large optional subsystems such as full DCE/RPC should stay out of the SwiftPM product unless there is a deliberate public API and linking decision.
- If upstream adds non-C source files under `lib`, moves headers, or splits libraries (`libdcerpc` already is a separate upstream project that SwiftSMB does not build), update the `Package.swift` excludes/sources, the forwarders, and `include/module.modulemap` so `swift build` compiles only the intended `libsmb2` client surface.
- Run `swift package clean` after moving the submodule. SwiftPM does not rebuild `SwiftSMB` when `libsmb2-private.h` changes, so the bridge keeps the old `struct smb2_context` field offsets (e.g. `clearError` writes `nterror` to the wrong place) and tests fail with stale NT statuses.
- Run `SWIFTSMB_SKIP_INTEGRATION_TESTS=1 swift test --traits EXIFKit` after dependency updates. If new wrapped functionality touches real SMB server behavior, start the Docker server with `source TestServer/up.sh`, run a focused integration test.
- The fork keeps upstream's CMake and autotools builds working unchanged (its additions build only with `HAVE_BUILTIN_AES_GCM`). After changing it, build it with CMake too (`cmake -S Vendored/libsmb2-SwiftSMB -B /tmp/b && cmake --build /tmp/b`; the configure step needs `python3`), since its CI runs on every push.

## Concurrency & Dispatch

- **Never run blocking libsmb2 or disk work on the Swift concurrency cooperative thread pool.** Hop to a dedicated serial queue and resume the caller with a checked continuation.
- **Never use `DispatchQueue.global()`.** The global concurrent queue has a limited thread pool subject to exhaustion under heavy system load. Blocking work dispatched there can hang when all threads are occupied, because a caller waiting on a semaphore or pipe may never see the dispatched block execute. Use dedicated serial dispatch queues (created with `DispatchQueue(label:)`) for all async work, especially producer/consumer patterns that block the caller for backpressure, like the transfer disk workers.

## Code Style & Commits

- **Before committing**, always format the code with:
  ```bash
  format.sh
  ```
- SwiftFormat may rewrite nearby numeric literals or trailing commas. That is expected; keep formatter output unless it causes a functional problem.

## Documentation

- The documentation is DocC, in three catalogs (`Sources/SwiftSMB/SwiftSMB.docc`, `Sources/SwiftSMBAVFoundation/SwiftSMBAVFoundation.docc`, `Sources/SwiftSMBEXIFKit/SwiftSMBEXIFKit.docc`), built into one website. `./build-docs.sh [directory]` builds it (default `.build/docs`); `HOSTING_BASE_PATH= ./build-docs.sh` builds it for the root of a server, to preview with `python3 -m http.server --directory .build/docs`. `.github/workflows/docs.yml` builds it with `--warnings-as-errors` and publishes it to GitHub Pages when a release is published, or by hand (`gh workflow run docs.yml`). Pull requests do not build it, so run `./build-docs.sh .build/docs --warnings-as-errors` after changing doc comments or articles, and before a release.
- Every public symbol keeps its doc comment, and every link in a comment or an article must resolve: the build fails on an unresolved one. Overloads need the disambiguation DocC suggests in its warning (for example `-(_,_,Range<Int64>?)`).
- `Package.swift` adds the `swift-docc-plugin` dependency only while `SWIFTSMB_DOCS` is set (`build-docs.sh` sets it), so packages that depend on SwiftSMB never resolve it. The script runs SwiftPM with `--build-system native`: swift-docc-plugin's default build system extracts the API of every header under the `libsmb2` target's path, which includes other platforms' headers (`<malloc.h>`) and fails on macOS. Drop the flag once the default works, or when SwiftPM removes the native build system (SwiftPM already warns that it is deprecated).
- Symbol links in articles and comments use `/`: ``SMBClient/openFile(_:path:stream:sharing:opLock:)``. A module cannot link to symbols or tutorials of another module that the plugin builds (the links resolve downward only), so `SwiftSMBAVFoundation` and `SwiftSMBEXIFKit` refer to `SMBClient` and `SMBError` with code spans, and every tutorial lives in the `SwiftSMB` catalog.
- The tutorials' listings are `Sources/SwiftSMB/SwiftSMB.docc/Resources/code/*.swift`, one complete file per step (a step's file is the previous step's plus the new code, so DocC can show the difference). They were compiled and run against the Docker test server (`TestServer/`, user `Anna`, password `1987`, share `Documents`) with the host replaced by `localhost:44445`. Compile every listing again after changing a public API they use. `Package.swift`-named listings (`connect-1-1`, `media-1-1`, `image-1-1`) are not Swift sources to compile.
- Changing the SDK-facing text of an article is not enough when its examples change: the same example often appears in `README.md`, in a tutorial, and in `Tests/SwiftSMBTests/Cookbook`. Keep the three alike.

## Versioning & Releases

- This project follows **Semantic Versioning** (`MAJOR.MINOR.PATCH`).
- Use the Conventional Commits specification for all commit messages.
- Use the `github-release` skill to draft the notes, choose the version, and publish.
- Omit sections that have no content (e.g., skip "Migration Guide" if there are no breaking changes).
