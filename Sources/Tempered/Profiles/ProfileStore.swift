import Foundation

/// The file operations the Profiles store needs, as a seam.
///
/// The store's atomicity is a claim about the *sequence* — write a sibling, then replace
/// the live file — so the sequence has to be observable. This protocol is what makes it
/// observable in a unit test without the test bundle touching the filesystem (the harness
/// rule: nothing in `Tests/` reaches disk, and `scripts/lint.sh` enforces it).
///
/// It is deliberately the smallest set of operations the store uses, and every one of them
/// is a file, not a directory tree: `LocalProfileStoreFiles` is the AppKit-free Foundation
/// half, and the store above it knows nothing about `FileManager`.
protocol ProfileStoreFiles: Sendable {
    /// The bytes at `url`, or `nil` when nothing is there — absence is not a failure.
    func read(_ url: URL) throws -> Data?

    /// Writes `data` to `url`, creating the containing directory if it does not exist.
    func write(_ data: Data, to url: URL) throws

    /// Puts `source` at `destination` in one step, replacing whatever was there. This is
    /// the atomic half: after it returns, a reader sees either the old file or the new
    /// one, never a half-written one.
    func replace(_ destination: URL, with source: URL) throws

    /// Removes `url` when it exists. Absence is not an error.
    func removeIfPresent(_ url: URL) throws
}

/// The real file operations: `FileManager` and `Data`, and nothing else.
///
/// `replace` is `FileManager.replaceItemAt` when the destination exists — the atomic swap
/// macOS provides — and a plain move for a first write. Both are one rename underneath, so
/// the store's "the previous save survives a crash mid-save" claim holds for a first save
/// and for every save after it.
struct LocalProfileStoreFiles: ProfileStoreFiles {
    func read(_ url: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }

    func replace(_ destination: URL, with source: URL) throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: destination.path) {
            _ = try manager.replaceItemAt(destination, withItemAt: source)
        } else {
            try manager.moveItem(at: source, to: destination)
        }
    }

    func removeIfPresent(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }
}

/// The store's file: one versioned container around the list of profiles.
///
/// A container rather than one file per profile because the store is small and the
/// operations are list-shaped (create, rename, delete — tickets 12 and 13): one file means
/// one atomic write per change, no directory that can be half-updated, and no orphaned
/// files. It is a JSON object so a person can read it, and its `schema_version` is the
/// first thing read — the keymap document's version-probe discipline, inherited.
struct ProfileStoreFile: Equatable, Sendable {
    /// The container format this build writes and the only one it reads.
    let schemaVersion: Int

    /// The profiles, in the order the sidebar lists them (the order they were saved).
    let profiles: [Profile]

    init(profiles: [Profile], schemaVersion: Int = ProfileStore.schemaVersion) {
        self.schemaVersion = schemaVersion
        self.profiles = profiles
    }
}

// MARK: - The store

/// Where **Profiles** live: the app's first persistent store
/// ([ADR 0003](../../../docs/adr/0003-profiles-stored-app-side.md)).
///
/// ## The rules this type keeps
///
/// - **The app's own data location.** `ProfileStore.app()` resolves Application Support —
///   never Documents, Desktop or Downloads, which macOS protects behind TCC. A store there
///   would make the app ask for consent to read its own data.
/// - **Absence is the empty state.** A first run has no file, `load()` answers `[]`, and
///   nothing is an error. The file is created by the first save.
/// - **Atomic writes.** A save encodes the whole list, writes it to a sibling
///   (`profiles.json.tmp`), and replaces the live file with it in one step. A crash
///   mid-save leaves the previous store whole; a failed write leaves it untouched and is
///   reported.
/// - **A corrupt store refuses whole, by name.** Anything this build cannot read —
///   not JSON, a missing field, a container or envelope version it does not know, two
///   profiles sharing an id — throws `ProfileStoreError` with a sentence that says what is
///   wrong. Nothing is half-loaded, and the app still launches.
///
/// ## What it is not
///
/// It does not decide *what* a profile is (`Profile`) or *when* one is taken
/// (`ProfilesModel`), and it never touches a keyboard: a profile is restorable input, and
/// applying one is Import's validated path (ticket 13). Nothing here records an active
/// profile, because nothing may.
struct ProfileStore: Sendable {
    /// The container format this build writes and the only one it reads. Bumping it is a
    /// deliberate act with a migration behind it.
    static let schemaVersion = 1

    /// The file's name inside the store's directory.
    static let fileName = "profiles.json"

    /// Where the file lives, or why there is nowhere to put it.
    ///
    /// A store whose location could not be resolved is still a store: `load()` and
    /// `save()` answer with the named failure, so the Profiles section can explain itself
    /// and the app keeps running.
    enum Location: Equatable, Sendable {
        case directory(URL)
        case unavailable(ProfileStoreError)
    }

    let location: Location

    private let files: any ProfileStoreFiles

    /// A store in `directory`, with the real filesystem unless a test injects its own.
    init(directory: URL, files: any ProfileStoreFiles = LocalProfileStoreFiles()) {
        location = .directory(directory)
        self.files = files
    }

    /// A store with a location that could not be resolved.
    init(location: Location, files: any ProfileStoreFiles = LocalProfileStoreFiles()) {
        self.location = location
        self.files = files
    }

    /// The store's directory, or `nil` when there is nowhere to put it.
    var directory: URL? {
        if case .directory(let directory) = location { return directory }
        return nil
    }

    /// The store's file, or `nil` when there is nowhere to put it.
    var fileURL: URL? {
        directory?.appendingPathComponent(Self.fileName)
    }

    // MARK: - Where the app's store lives

    /// The store this launch uses: the app's own data location, unless a UI test asked for
    /// a directory by name (`--ui-test-profile-directory`, honoured only with Demo Mode —
    /// `UITestLaunch`).
    ///
    /// Never throws: a machine that will not give the app an Application Support folder
    /// gets a store that says so, not a launch that fails.
    static func app(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        files: any ProfileStoreFiles = LocalProfileStoreFiles()
    ) -> ProfileStore {
        if UITestLaunch.demoOption(arguments: arguments) != nil,
           let directory = UITestLaunch.profileDirectory(arguments: arguments) {
            return ProfileStore(directory: URL(fileURLWithPath: directory, isDirectory: true), files: files)
        }

        do {
            let support = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            return ProfileStore(
                directory: support
                    .appendingPathComponent(AppInfo.displayName, isDirectory: true)
                    .appendingPathComponent("Profiles", isDirectory: true),
                files: files
            )
        } catch {
            return ProfileStore(
                location: .unavailable(
                    .locationUnavailable(
                        "macOS did not provide an Application Support folder: \(error.localizedDescription)"
                    )
                ),
                files: files
            )
        }
    }

    /// A store whose files come from `files`, at a nominal path that is never touched.
    ///
    /// The seam a unit test uses for the store's *format* — corruption, versions, atomic
    /// writes — since the test bundle may not name a filesystem path itself
    /// (`scripts/lint.sh`: an app-hosted test that built a path from `#filePath` or reached
    /// for `FileManager` would trip the Documents-folder TCC prompt). Nothing in the app
    /// calls it, and the path names nothing: `files` is what answers.
    static func injected(
        _ files: any ProfileStoreFiles,
        named name: String = "TemperedProfilesTestStore"
    ) -> ProfileStore {
        ProfileStore(directory: URL(fileURLWithPath: "/" + name, isDirectory: true), files: files)
    }

    /// A store in a fresh directory under the system temporary directory, for a unit test
    /// that needs the real filesystem.
    ///
    /// The test bundle may not touch disk itself (`scripts/lint.sh`: the app-hosted test
    /// host would trip the Documents-folder TCC prompt), so the temp directory is made
    /// here, in the app target, behind this seam. Nothing in the app calls it.
    static func ephemeral(files: any ProfileStoreFiles = LocalProfileStoreFiles()) throws -> ProfileStore {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TemperedProfiles-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw ProfileStoreError.locationUnavailable(
                "A temporary folder could not be made: \(error.localizedDescription)"
            )
        }
        return ProfileStore(directory: directory, files: files)
    }

    // MARK: - Reading and writing

    /// Every profile in the store, in stored order.
    ///
    /// `[]` for a store that has never been written — the first run is the empty state, not
    /// an error. Throws `ProfileStoreError` for a store this build cannot read, naming what
    /// is wrong; nothing is returned in that case, because a partial list would look like a
    /// list that lost a profile.
    func load() throws -> [Profile] {
        let fileURL = try resolvedFileURL()

        let data: Data?
        do {
            data = try files.read(fileURL)
        } catch {
            throw ProfileStoreError.unreadableStore(
                "The file could not be read: \(error.localizedDescription)"
            )
        }
        guard let data else { return [] }
        return try ProfileStoreFile(decoding: data).profiles
    }

    /// Replaces the store with `profiles`, atomically.
    ///
    /// The whole list is written every time: the store is a file, so a profile removed from
    /// `profiles` is removed from disk. The new bytes go to a sibling first and the live
    /// file is replaced with it in one step, so a failure — or a crash — leaves the
    /// previous store exactly as it was.
    func save(_ profiles: [Profile]) throws {
        let fileURL = try resolvedFileURL()

        let data: Data
        do {
            data = try ProfileStoreFile(profiles: profiles).encoded()
        } catch {
            throw ProfileStoreError.writeFailed(
                "The profiles could not be written as JSON: \(error.localizedDescription)"
            )
        }

        let temporaryURL = fileURL.appendingPathExtension("tmp")
        do {
            try files.write(data, to: temporaryURL)
            try files.replace(fileURL, with: temporaryURL)
        } catch {
            // A sibling left behind is not a store; a failed save must not leave litter
            // beside the file the next launch reads.
            try? files.removeIfPresent(temporaryURL)
            throw ProfileStoreError.writeFailed(error.localizedDescription)
        }
    }

    /// The file's URL, or the named reason there is not one.
    private func resolvedFileURL() throws -> URL {
        switch location {
        case .directory(let directory):
            return directory.appendingPathComponent(Self.fileName)
        case .unavailable(let error):
            throw error
        }
    }
}

// MARK: - The container, as JSON

extension ProfileStoreFile {
    /// The bytes the store writes.
    ///
    /// Sorted keys and a fixed date spelling make two saves of one list byte-identical —
    /// the keymap document's diff-stability rule, inherited — and the file ends with one
    /// newline so a diff's last line is not "no newline at end of file".
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(self)
        data.append(0x0A)
        return data
    }

    /// Reads a store, refusing a container version this build does not know — whole, and
    /// naming the version it found.
    ///
    /// The version is read **first**, on its own, exactly as the keymap document reads its
    /// own: nothing else about the file is trusted until the version is.
    init(decoding data: Data) throws {
        let version: Int
        do {
            version = try JSONDecoder().decode(SchemaVersionProbe.self, from: data).schemaVersion
        } catch {
            throw ProfileStoreError.unreadableStore(
                JSONDecodingFailure.describe(error, subject: "It is not a Tempered Profiles store")
            )
        }
        guard version == ProfileStore.schemaVersion else {
            throw ProfileStoreError.unsupportedSchemaVersion(found: version)
        }

        let decoded: ProfileStoreFile
        do {
            decoded = try JSONDecoder().decode(ProfileStoreFile.self, from: data)
        } catch let error as ProfileStoreError {
            // A profile's own version refusal, already named: it stays exactly as it was.
            throw error
        } catch {
            throw ProfileStoreError.unreadableStore(
                JSONDecodingFailure.describe(error, subject: "It is not a Tempered Profiles store")
            )
        }

        guard Set(decoded.profiles.map(\.id)).count == decoded.profiles.count else {
            throw ProfileStoreError.unreadableStore(
                "Two profiles share one id, so neither can be edited on its own."
            )
        }
        self = decoded
    }

    /// The version field alone — the first thing read.
    private struct SchemaVersionProbe: Decodable {
        let schemaVersion: Int

        enum CodingKeys: String, CodingKey {
            case schemaVersion = "schema_version"
        }
    }
}

extension ProfileStoreFile: Codable {
    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case profiles
    }
}
