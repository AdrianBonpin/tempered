import XCTest
@testable import Tempered

/// **A settings file**: what Profiles' Import reads and Export writes, with no keyboard in
/// sight.
///
/// The format is the Profile envelope `Profile.encoded()` writes — a profile is a document
/// with a name on it — and a bare keymap document (what the right rail's Export writes) is
/// accepted too, with its envelope defaulted from what the file does say. Everything here is
/// a two-value question (bytes in, a Profile or a named refusal out), so nothing in this file
/// builds a session, a panel or a window: those are pinned in `ProfilesFileImportTests` (the
/// model) and `ProfilesUITests` (the sidebar).
final class ProfileFileTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// The instant an import with no envelope to read from records.
    private let now = Date(timeIntervalSince1970: 1_796_300_000)

    /// A document at a version other than the one this build reads, for the two version
    /// refusals.
    private func document(version: Int) -> KeymapArchive {
        let archive = KeymapArchiveFixtures.archive()
        return KeymapArchive(
            schemaVersion: version,
            device: archive.device,
            physicalLayout: archive.physicalLayout,
            layers: archive.layers,
            combos: archive.combos,
            customBehaviours: archive.customBehaviours
        )
    }

    // MARK: - The round trip

    /// The ticket's fourth criterion, as a value: the bytes Export writes for a Profile read
    /// back as **that Profile** — same identity, same title, same icon and colour, same
    /// origin, same instant, same document.
    func testAProfileExportedAndImportedIsTheSameProfile() throws {
        let profile = ProfileFixtures.profile(title: "Travel board", icon: .flame, color: .amber)

        let data = try profile.encoded()
        let imported = try ProfileFile.profile(from: data, created: now)

        XCTAssertEqual(imported, profile)
        XCTAssertEqual(imported.id, profile.id, "a Profile's identity survives the file")
        XCTAssertEqual(imported.created, profile.created, "the recorded instant survives the file")
        XCTAssertEqual(try imported.document.encoded(), try profile.document.encoded())
    }

    /// A bare keymap document — the right rail's Export — is a settings file too: the payload
    /// is the same payload, and the envelope is filled in from the only facts the file has.
    func testABareKeymapDocumentBecomesAProfileWithItsKeyboardsName() throws {
        let archive = KeymapArchiveFixtures.archive()

        let imported = try ProfileFile.profile(from: try archive.encoded(), created: now)

        XCTAssertEqual(imported.document, archive, "the document is the file's document")
        XCTAssertEqual(imported.title, TemperProfile.deviceName, "the title defaults to the keyboard's own name")
        XCTAssertEqual(imported.originDeviceName, TemperProfile.deviceName)
        XCTAssertEqual(imported.icon, ProfileIcon.default)
        XCTAssertEqual(imported.color, ProfileColor.default)
        XCTAssertEqual(imported.created, ProfileTimestamp.normalised(now))
    }

    /// Two imports of one bare document are two profiles, not one: with no envelope to read
    /// an identity from, each import is its own.
    func testTwoImportsOfABareDocumentAreTwoProfiles() throws {
        let data = try KeymapArchiveFixtures.archive().encoded()

        let first = try ProfileFile.profile(from: data, created: now)
        let second = try ProfileFile.profile(from: data, created: now)

        XCTAssertNotEqual(first.id, second.id)
    }

    /// An envelope with no title in it is given the one fact the file does have, because a
    /// row nobody can name is a row nobody can find.
    func testAnUntitledProfileFallsBackToItsKeyboardsName() throws {
        let untitled = ProfileFixtures.profile(title: "   ")

        let imported = try ProfileFile.profile(from: try untitled.encoded(), created: now)

        XCTAssertEqual(imported.title, TemperProfile.deviceName)
        XCTAssertEqual(imported.id, untitled.id, "the identity is still the file's")
    }

    // MARK: - Versions, each in its own words

    /// An envelope at a version this build does not read is refused whole, naming the version
    /// it found and the version it reads — and it is not confused with a corrupt file.
    func testAnUnsupportedProfileVersionIsRefusedInTheEnvelopesOwnWords() throws {
        // The smallest file that is *shaped* like a Profile envelope at version 2: the
        // version is read first, so nothing else about it has to be well formed — which is
        // the whole point of the version probe.
        let error = try importFailure(from: Data(#"{"schema_version": 2, "document": {}}"#.utf8))

        XCTAssertEqual(error, .unsupportedProfileSchemaVersion(found: 2))
        XCTAssertTrue(error.message.contains("version 2"), error.message)
        XCTAssertTrue(error.message.contains("version \(Profile.schemaVersion)"), error.message)
        XCTAssertTrue(error.message.contains("Nothing was imported"), error.message)
    }

    /// A bare document at a version this build does not read has its own sentence too: the
    /// document's format and the Profile's envelope are different formats, and saying so is
    /// what lets a person act on it.
    func testAnUnsupportedDocumentVersionIsRefusedInTheDocumentsOwnWords() throws {
        let error = try importFailure(from: try document(version: 2).encoded())

        XCTAssertEqual(error, .unsupportedDocumentSchemaVersion(found: 2))
        XCTAssertTrue(error.message.contains("version 2"), error.message)
        XCTAssertTrue(error.message.contains("version \(KeymapArchive.schemaVersion)"), error.message)
        XCTAssertTrue(error.message.contains("Nothing was imported"), error.message)
    }

    /// The payload inside an envelope has a version of its own, and it is refused by the same
    /// rule: a profile whose document is newer is a profile this build could misread.
    func testAnUnsupportedVersionInsideAProfileNamesThePayload() throws {
        let newer = ProfileFixtures.profile(document: document(version: 2))

        let error = try importFailure(from: try newer.encoded())

        XCTAssertEqual(error, .unsupportedDocumentSchemaVersion(found: 2))
        XCTAssertTrue(error.message.contains("keymap document"), error.message)
    }

    // MARK: - Not a settings file at all

    /// Bytes that are not JSON, and JSON that is neither a Profile nor a document, are told
    /// apart from a version refusal — "it is not a settings file" and "it is a newer settings
    /// file" ask a person to do different things.
    func testAFileThatIsNotASettingsFileIsRefusedAsThat() throws {
        let notJSON = try importFailure(from: Data("{ this is not a settings file".utf8))
        guard case .unreadableFile(let detail) = notJSON else {
            return XCTFail("a file that is not JSON is not a version refusal: \(notJSON)")
        }
        XCTAssertTrue(detail.contains("not a Tempered settings file"), detail)

        let neither = try importFailure(from: Data("{\"schema_version\": 1, \"name\": \"nothing\"}".utf8))
        guard case .unreadableFile(let other) = neither else {
            return XCTFail("a JSON object that is neither a Profile nor a document is refused as that: \(neither)")
        }
        XCTAssertTrue(
            other.contains("neither a Profile nor a keymap document"),
            "the sentence says what the file could have been: \(other)"
        )
    }

    // MARK: - Structurally invalid: refused whole, with every reason

    /// A Profile whose document does not hold together is refused **whole**: nothing is
    /// imported, and the reasons are the structural validator's own, one per part.
    func testAStructurallyInvalidProfileIsRefusedWithEveryReason() throws {
        let duplicated = KeymapArchiveFixtures.archive(
            layers: [
                KeymapArchiveFixtures.layer(id: 0, name: "KEY"),
                KeymapArchiveFixtures.layer(id: 0, name: "CTL"),
            ],
            combos: []
        )

        let error = try importFailure(from: try ProfileFixtures.profile(document: duplicated).encoded())

        guard case .structurallyInvalid(let issues) = error else {
            return XCTFail("expected a structural refusal, got \(error)")
        }
        XCTAssertEqual(issues, KeymapArchiveStructure.issues(in: duplicated))
        XCTAssertEqual(issues.count, 1)
        XCTAssertTrue(error.message.contains("Nothing was imported"), error.message)
        XCTAssertTrue(error.message.contains("one keymap"), error.message)
    }

    /// The same rule for a bare document, so neither format is a way around the check.
    func testAStructurallyInvalidBareDocumentIsRefusedToo() throws {
        let duplicated = KeymapArchiveFixtures.archive(
            layers: [
                KeymapArchiveFixtures.layer(id: 0, name: "KEY"),
                KeymapArchiveFixtures.layer(id: 0, name: "CTL"),
            ],
            combos: []
        )

        let error = try importFailure(from: try duplicated.encoded())

        guard case .structurallyInvalid(let issues) = error else {
            return XCTFail("expected a structural refusal, got \(error)")
        }
        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(error.issues, issues, "the issues are reachable as issues, not only as a sentence")
    }

    // MARK: - The name Export suggests

    /// A Profile exports as `<title>-profile.json`, so a folder of exports says which is the
    /// document and which is the Profile — and a title that would steer a save panel
    /// somewhere else cannot.
    func testTheSuggestedFilenameIsTheProfilesOwnTitle() {
        XCTAssertEqual(
            ProfileFile.suggestedFilename(for: ProfileFixtures.profile(title: "Travel board")),
            "Travel-board-profile.json"
        )
        XCTAssertEqual(
            ProfileFile.suggestedFilename(for: ProfileFixtures.profile(title: "Home/Work")),
            "Home-Work-profile.json"
        )
        XCTAssertEqual(
            ProfileFile.suggestedFilename(for: ProfileFixtures.profile(title: "   ")),
            "profile.json",
            "a title with nothing in it is not a file called -profile.json"
        )
        XCTAssertEqual(
            ProfileFile.suggestedFilename(for: ProfileFixtures.profile(title: "RanTemper")),
            "RanTemper-profile.json"
        )
        XCTAssertEqual(ProfileFile.fileExtension, KeymapArchive.fileExtension, "both are JSON documents")
    }

    // MARK: - Helpers

    /// The refusal a file produces, or a failure when it is accepted.
    private func importFailure(from data: Data) throws -> ProfileFileReadError {
        do {
            let profile = try ProfileFile.profile(from: data, created: now)
            XCTFail("expected a refusal, got \(profile.title)")
            return .unreadableFile("accepted")
        } catch let error as ProfileFileReadError {
            return error
        }
    }
}
