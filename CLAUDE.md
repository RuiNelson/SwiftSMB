# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

SwiftSMB is a Swift 6.4 package (Apple platforms, Linux, Android, Windows) that wraps the C library libsmb2 in an async
API for SMB2/SMB3 file shares.

## Commands

libsmb2 is a Git submodule; a fresh clone needs `git submodule update --init`.

```bash
swift build --traits EXIFKit
./format.sh                                        # swiftformat, rules in .swiftformat
swiftformat Sources Tests Package.swift --lint     # check only

# Unit tests, no server needed (what CI runs). Drop SWIFTSMB_SKIP_FUZZ_TESTS after changing the cache.
SWIFTSMB_SKIP_INTEGRATION_TESTS=1 SWIFTSMB_SKIP_FUZZ_TESTS=1 swift test --traits EXIFKit

# One suite or test: a regex over type and function names, not display names
SWIFTSMB_SKIP_INTEGRATION_TESTS=1 swift test --traits EXIFKit --filter SMBPathSafetyTests

# Everything, against Samba in Docker on localhost:44445
docker ps --filter ancestor=swiftsmb-test-server   # already running?
source TestServer/up.sh                            # rebuilds and replaces the container; down.sh removes it
swift test --traits EXIFKit

zsh asan.sh --filter SMBNotify                     # AddressSanitizer, macOS; arguments go to swift test
./build-docs.sh .build/docs --warnings-as-errors   # DocC site, as the release workflow builds it
```

- Without `--traits EXIFKit`, `SwiftSMBEXIFKit` and its tests compile empty, so a build proves nothing about them.
- `SWIFTSMB_SKIP_INTEGRATION_TESTS` is read by `Package.swift` and removes the `SwiftSMBTests` target altogether.
- `SWIFTSMB_INTEGRATION_PARALLELISM=1` runs the integration tests one at a time (default 4).
- Cache fuzz tests: `SWIFTSMB_CACHE_FUZZ_SEED=<seed>` replays a failure, `SWIFTSMB_CACHE_FUZZ_SCALE=<n>` runs longer,
  `SWIFTSMB_CACHE_FUZZ_LOG_LINES=<n>` lists more steps.
- CI (macOS, Linux, Windows, Android build) runs on push, and skips when every commit is `docs:`, `style:` or marked
  `[skip-ci]`. Integration tests run only by hand, from `integration.yml`.

## Architecture

Three layers, each hidden from the one above:

1. **`Vendored/libsmb2-SwiftSMB`**: our fork of libsmb2, as a submodule. `Package.swift` compiles its `lib/` directly;
   `Sources/libsmb2` only holds the SwiftPM glue (module map, per-platform `config.h`, Windows shims). Changes to the C
   code belong in the fork, each with an entry in its `MODS.md` and a `libsmb2-SwiftSMB (MODS.md Mx)` comment. The
   product is a dynamic library because of the LGPL.
2. **`Sources/SwiftSMB/Bridge`** (internal): `Bridge`, static functions over a `Bridge.Context`. Nearly all C calls and
   `import SMB2` live here.
3. **`Sources/SwiftSMB/PublicAPI`**: `SMBClient`, `SMBFile`, `SMBDirectory`, the cache, and their value types.
   `SMBClientProtocol` and `SMBFileProtocol` exist so that adopters can substitute test doubles; API that returns a type
   only SwiftSMB can create stays on the concrete class.

`SwiftSMBAVFoundation` (byte-range streaming to AVPlayer) and `SwiftSMBEXIFKit` (image metadata, behind the `EXIFKit`
trait) are built on the public API.

### Concurrency in the bridge

- libsmb2 contexts are not thread-safe. Each `Context` has a serial queue, and everything that touches `context.raw` runs
  there through `Bridge.perform(context:_:)`; blocking C calls never run on the cooperative pool. Functions named
  `_something` are the synchronous bodies and assume they are already on the queue.
- Operations on one connection run in order. Positional reads and writes and stats are the exception: consecutive ones
  join an `OverlappedBatch` (`Bridge-Overlapped.swift`) and share the connection. Any other operation closes the batch.
- `smb2_init_context` and `smb2_destroy_context` also take `lifecycleLock`, since they touch process-wide state.
- A queued PDU keeps its callback data until its last callback, possibly after the caller gave up. State passed to C is
  retained with `Unmanaged` and released through `releaseWhenFinished`, which leaks it on purpose if the request never
  finished.
- libsmb2 frees the handles still open when a context is destroyed, so Swift detaches them and must not free them again.
- `deinit` cannot await: it uses the `...InBackground` variants.
- Server replies are untrusted: decode raw ones with `ReplyReader`, which checks every offset and length.

### Public operations

- Public client operations run inside `withOperation`, which is how `closeGracefully()` knows what to drain (nested calls
  are still admitted while draining) and how the keep-alive knows the connection is busy.
- Paths go through `SMBPathValidation` before they reach the bridge: relative to the share, `/`-separated, `..` never
  leaving the share, spelling and Unicode normalization untouched.
- Shared mutable state is held in `Protected` / `ProtectedHandle`, with a label.

### Errors

- `SMBError`: what the server or libsmb2 reported.
- `SMBFileTransferErrors`: problems with the files of a transfer, `copyFile` or `createDirectory`.
- `SMBMisuseError`: use after close. It asserts in debug builds and throws in release. When the library itself may race
  with a close, or a test wants the release behaviour, wrap the code in
  `SMBMisuseScope.$assertsOnMisuse.withValue(false)`.
- Arguments no correct program passes (zero block size, non-positive timeout) are `precondition` failures.

### Block-level cache

`SMBBlockLevelReadCache` is the protocol, and its documentation is the contract: the connection only reports what it
reads and changes, the cache owns every policy. `SMBReferenceCache` is the bundled implementation, over an
`SMBCache.Storage`.

The hard part is ordering, because reports from concurrent tasks can reach the cache in a different order than the server
applied them. `OpenFileRegistry`, shared by a client and its forks, tracks open files across renames and deletes and
detects reports that overlapped a change, whose paths are then invalidated. Any new operation that reads or changes the
server must report to the cache, including when it fails, since the server may have applied it. `CacheSimulation` in the
unit tests replays the client's calls with random interleavings against a simulated server: keep it in step with the
calls the client really makes.

## Tests

- Swift Testing, not XCTest. `SwiftSMBUnitTests` is offline; `SwiftSMBTests` needs the server.
- Integration suites carry `.tags(.integration)` and `.serverConcurrencyLimit`; without the limit the Samba container
  falls behind and unrelated tests time out. Use `uniquePath()` for remote files.
- Shares, users and fixture files are defined in `TestServer/Dockerfile` and mirrored in
  `Tests/SwiftSMBTests/Bridge/IntegrationSupport.swift`.
- `Tests/SwiftSMBTests/Cookbook` runs the examples of the README and the DocC articles: change them together.

## Conventions

- Files that use libc symbols need `#if canImport(Android) import Android #endif`; platform differences belong in
  `Bridge-Platform.swift`.
- On Windows the SMB2 module pulls in `<windows.h>`: qualify clashing names, such as `Foundation.UUID`.
- A public API change also touches the DocC catalog (`Sources/*/*.docc`, tutorial listings in `Resources/code`
  included), the README and, for breaking changes in 6.0.0, `Documentation/Migration_540_600.md`. Nothing compiles the
  tutorial listings.
- Releases follow the `github-release` skill in `.agents/skills`.
