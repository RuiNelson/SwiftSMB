@testable import SwiftSMB
import Foundation
import Testing

/// Names that start with a combining mark, which `String` takes as one `Character` with the separator before them.
struct CachePathSeparatorTests {
    @Test("paths are taken apart at every separator")
    func pathArithmetic() {
        let bytes = { (path: String) in Array(path.utf8) }
        #expect(bytes(CachePath.rebase("dir/\u{301}x", from: "dir", to: "new")) == bytes("new/\u{301}x"))
        #expect(bytes(CachePath.normalize("dir\\\u{301}x")) == bytes("dir/\u{301}x"))
        #expect(CachePath.child("a/\u{301}x", of: "dir") == nil)
    }

    @Test("a file renamed with its directory is still dropped by a change under another case")
    func renameThenChange() async {
        let cache = SMBReferenceCache(configuration: .init())
        await cache.storeBlock(Data("old".utf8), path: "dir/\u{301}x", offset: 0, source: .upload, request: nil)
        await cache.didRename(from: "dir", to: "new")
        #expect(await cache.cachedRanges(path: "new/\u{301}x") == [0 ..< 3])
        await cache.invalidate(path: "new/\u{301}X")
        #expect(await cache.cachedRanges(path: "new/\u{301}x").isEmpty)
    }
}
