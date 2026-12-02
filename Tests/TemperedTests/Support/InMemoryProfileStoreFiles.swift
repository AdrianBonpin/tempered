import Foundation
@testable import Tempered

/// A Profile store's bytes in a dictionary: no filesystem at all.
///
/// Two reasons it is a double rather than a temporary directory. The suite's hard rule is
/// that nothing in `Tests/` reaches the filesystem (the app-hosted test host would trip the
/// Documents-folder TCC prompt, and `scripts/lint.sh` fails the gate), and the store's
/// **atomicity** is a claim about the *sequence* of file operations — write a sibling,
/// then replace — which only a recorder can see.
///
/// The real implementation (`LocalProfileStoreFiles`) is exercised by the round-trip tests
/// that use `ProfileStore.ephemeral()`, which is the app target's own temp-directory seam.
final class InMemoryProfileStoreFiles: ProfileStoreFiles, @unchecked Sendable {
    /// One file operation, in the order it happened.
    struct Operation: Equatable {
        enum Kind: Equatable {
            case write
            case replace
            case remove
        }

        let kind: Kind
        /// The file written, replaced, or removed.
        let url: URL
        /// The source of a `replace`, `nil` otherwise.
        let source: URL?
    }

    private let lock = NSLock()
    private var storage: [URL: Data]
    private var recorded: [Operation] = []

    /// When true, every write fails — the disk-full path.
    var failsWrites = false

    init(files: [URL: Data] = [:]) {
        storage = files
    }

    var operations: [Operation] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func bytes(at url: URL) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return storage[url]
    }

    /// Seeds or replaces a file without recording an operation — how a test lays down a
    /// store that is already there (or already corrupt) before the store reads it.
    func seed(_ data: Data, at url: URL) {
        lock.lock()
        defer { lock.unlock() }
        storage[url] = data
    }

    // MARK: - ProfileStoreFiles

    func read(_ url: URL) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return storage[url]
    }

    func write(_ data: Data, to url: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(Operation(kind: .write, url: url, source: nil))
        guard !failsWrites else { throw CocoaError(.fileWriteNoPermission) }
        storage[url] = data
    }

    func replace(_ destination: URL, with source: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(Operation(kind: .replace, url: destination, source: source))
        guard !failsWrites else { throw CocoaError(.fileWriteNoPermission) }
        storage[destination] = storage[source]
        storage[source] = nil
    }

    func removeIfPresent(_ url: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(Operation(kind: .remove, url: url, source: nil))
        storage[url] = nil
    }
}
