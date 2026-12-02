import XCTest
@testable import Tempered

/// Ticket 14's criteria, at the model: **a settings file imports into the Profiles list with no
/// keyboard connected**, a bad file creates nothing, and an exported Profile is the Profile.
///
/// ## Why there is no session in most of these
///
/// That absence is the ticket's first criterion. `ProfilesModel.importProfile` takes no
/// `StudioClient` and consults no session, so a test that never builds one is not *pretending*
/// there is no keyboard — there is no keyboard anywhere in the process. The one test that does
/// build a session (`…AppliesThroughTheSameValidatedPath`) is about what happens afterwards: an
/// offline-created Profile is applied through the same validated Import path as any other,
/// which is the only place a keyboard has anything to say about it.
///
/// The panels are the in-memory seam (`InMemoryProfileFileIO`) and the store is the store's own
/// seam (`InMemoryProfileStoreFiles`), so nothing here touches a window or a disk.
@MainActor
final class ProfilesFileImportTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - Fixtures

    private func makeModel(
        storeFiles: InMemoryProfileStoreFiles,
        panels: InMemoryProfileFileIO
    ) -> ProfilesModel {
        ProfilesModel(
            store: ProfileStore.injected(storeFiles),
            files: panels,
            now: { ProfileFixtures.created }
        )
    }

    /// The store's file, taken from the store rather than built here: the test bundle may not
    /// name a filesystem path itself (`scripts/lint.sh`).
    private func liveURL(_ model: ProfilesModel) throws -> URL {
        try XCTUnwrap(model.store.fileURL)
    }

    /// A store already holding `profiles`, laid down through the store's own encoder.
    private func seededStoreFiles(_ profiles: [Profile]) throws -> InMemoryProfileStoreFiles {
        let files = InMemoryProfileStoreFiles()
        let store = ProfileStore.injected(files)
        files.seed(try ProfileStoreFile(profiles: profiles).encoded(), at: try XCTUnwrap(store.fileURL))
        return files
    }

    /// A document at a version other than the one this build reads.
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

    // MARK: - Criterion 1: a valid file becomes a Profile, with no keyboard

    /// The first criterion, exactly: importing a *bare keymap document* — the file the right
    /// rail's Export writes — creates a Profile in the list with its metadata filled in, and
    /// there is no session in this test to consult.
    func testAValidSettingsFileBecomesAProfileWithNoKeyboardConnected() async throws {
        let archive = KeymapArchiveFixtures.archive()
        let storeFiles = InMemoryProfileStoreFiles()
        let panels = InMemoryProfileFileIO()
        panels.choose("RanTemper-keymap.json", try archive.encoded())
        let model = makeModel(storeFiles: storeFiles, panels: panels)
        await model.load()
        XCTAssertEqual(model.state, .empty)

        let result = await model.importProfile()
        let imported = try XCTUnwrap(result)

        XCTAssertEqual(model.state, .ready([imported]), "the file is in the list")
        XCTAssertEqual(imported.document, archive, "the Profile's payload is the file's document")
        XCTAssertEqual(imported.title, TemperProfile.deviceName, "the title is filled in from the keyboard the file names")
        XCTAssertEqual(imported.originDeviceName, TemperProfile.deviceName)
        XCTAssertEqual(imported.icon, ProfileIcon.default)
        XCTAssertEqual(imported.color, ProfileColor.default)
        XCTAssertEqual(imported.created, ProfileFixtures.created, "the injected clock is the recorded instant")
        XCTAssertNil(model.saveFailure)

        // And it is stored, not only listed: a relaunch over the same bytes finds it.
        let relaunched = makeModel(storeFiles: storeFiles, panels: InMemoryProfileFileIO())
        await relaunched.load()
        XCTAssertEqual(relaunched.state, .ready([imported]), "the import was written to the store")
    }

    /// The second criterion's teeth: a structurally invalid file is refused **whole** — nothing
    /// is created, and every reason is named against the part it is about.
    func testAStructurallyInvalidFileCreatesNothingAndNamesEveryReason() async throws {
        let duplicated = KeymapArchiveFixtures.archive(
            layers: [
                KeymapArchiveFixtures.layer(id: 0, name: "KEY"),
                KeymapArchiveFixtures.layer(id: 0, name: "CTL"),
            ],
            combos: []
        )
        let panels = InMemoryProfileFileIO()
        panels.choose("broken-profile.json", try ProfileFixtures.profile(document: duplicated).encoded())
        let storeFiles = InMemoryProfileStoreFiles()
        let model = makeModel(storeFiles: storeFiles, panels: panels)
        await model.load()

        let imported = await model.importProfile()

        XCTAssertNil(imported, "nothing was imported")
        XCTAssertEqual(model.state, .empty, "the list is unchanged")
        XCTAssertNil(
            storeFiles.bytes(at: try liveURL(model)),
            "nothing was created: a refused file is never stored"
        )

        let report = try XCTUnwrap(model.fileReport)
        XCTAssertEqual(report.verdict, .refused)
        XCTAssertTrue(report.headline.contains("Nothing was imported"), report.headline)
        XCTAssertTrue(report.headline.contains("one keymap"), "the headline says what kind of refusal it is: \(report.headline)")
        XCTAssertEqual(
            report.lines,
            KeymapArchiveStructure.issues(in: duplicated).map(\.summary),
            "every reason, against the part it is about"
        )
        XCTAssertFalse(report.lines.isEmpty)
    }

    /// An unsupported schema version is refused **in its own words** — not as a corrupt file,
    /// and not as a structural refusal: the person is told to update Tempered.
    func testAnUnsupportedSchemaVersionIsRefusedInItsOwnWords() async throws {
        let panels = InMemoryProfileFileIO()
        panels.choose("future-keymap.json", try document(version: 2).encoded())
        let storeFiles = InMemoryProfileStoreFiles()
        let model = makeModel(storeFiles: storeFiles, panels: panels)
        await model.load()

        let imported = await model.importProfile()
        XCTAssertNil(imported)
        XCTAssertEqual(model.state, .empty)
        XCTAssertNil(storeFiles.bytes(at: try liveURL(model)))

        let report = try XCTUnwrap(model.fileReport)
        XCTAssertEqual(report.verdict, .refused)
        XCTAssertTrue(report.headline.contains("version 2"), report.headline)
        XCTAssertTrue(report.headline.contains("version \(KeymapArchive.schemaVersion)"), report.headline)
        XCTAssertTrue(report.headline.contains("Nothing was imported"), report.headline)
        XCTAssertTrue(report.lines.isEmpty, "a version refusal has no parts to name")
    }

    /// A file that is not a settings file at all is told apart from a version refusal, and
    /// creates nothing.
    func testAFileThatIsNotASettingsFileIsRefusedAndCreatesNothing() async throws {
        let panels = InMemoryProfileFileIO()
        panels.choose("notes.txt", Data("this is not a settings file".utf8))
        let storeFiles = InMemoryProfileStoreFiles()
        let model = makeModel(storeFiles: storeFiles, panels: panels)
        await model.load()

        let imported = await model.importProfile()
        XCTAssertNil(imported)
        XCTAssertEqual(model.state, .empty)
        XCTAssertNil(storeFiles.bytes(at: try liveURL(model)))

        let report = try XCTUnwrap(model.fileReport)
        XCTAssertEqual(report.verdict, .refused)
        XCTAssertTrue(report.headline.contains("not a Tempered settings file"), report.headline)
    }

    /// The same Profile cannot be imported twice: a second import of the same file is refused
    /// by name rather than stored with a duplicate identity, which the *store* refuses whole —
    /// a list that would stop loading is worse than a refusal.
    func testImportingTheSameProfileTwiceIsRefusedRatherThanDuplicated() async throws {
        let profile = ProfileFixtures.profile(title: "Travel board")
        let storeFiles = try seededStoreFiles([profile])
        let panels = InMemoryProfileFileIO()
        panels.choose("Travel-board-profile.json", try profile.encoded())
        let model = makeModel(storeFiles: storeFiles, panels: panels)
        await model.load()
        let before = storeFiles.bytes(at: try liveURL(model))

        let imported = await model.importProfile()

        XCTAssertNil(imported)
        XCTAssertEqual(model.state, .ready([profile]), "the list is exactly what it was")
        XCTAssertEqual(storeFiles.bytes(at: try liveURL(model)), before, "nothing was written")
        let report = try XCTUnwrap(model.fileReport)
        XCTAssertEqual(report.verdict, .refused)
        XCTAssertTrue(report.headline.contains("already in the list"), report.headline)
        XCTAssertTrue(
            report.headline.contains("Travel board"),
            "the refusal names the Profile it collided with: \(report.headline)"
        )
    }

    /// A Profile imported on top of an existing one lands **beside** it: the list is one list,
    /// whatever the two files' origins.
    func testAnImportedProfileLandsBesideAStoredOne() async throws {
        let stored = ProfileFixtures.profile(title: "RanTemper")
        let storeFiles = try seededStoreFiles([stored])
        let incoming = ProfileFixtures.profile(
            id: UUID(uuidString: "4D2B7C11-2A3F-4C88-9B6E-7F1A2C3D4E5F")!,
            title: "Travel board",
            created: ProfileFixtures.created.addingTimeInterval(60)
        )
        let panels = InMemoryProfileFileIO()
        panels.choose("Travel-board-profile.json", try incoming.encoded())
        let model = makeModel(storeFiles: storeFiles, panels: panels)
        await model.load()
        XCTAssertEqual(model.state, .ready([stored]))

        let result = await model.importProfile()
        let imported = try XCTUnwrap(result)

        XCTAssertEqual(imported, incoming)
        XCTAssertEqual(model.state, .ready([stored, incoming]), "offline and connected imports are one list")
    }

    // MARK: - Criterion 3: the copy says where the real check happens

    /// The import surface states that full device-level validation happens **at apply time**.
    /// The sentence is the section's (`ProfileSectionCopy.importNote`) and it is repeated in the
    /// report a person reads after an import, so the offline path never implies more safety
    /// than it has.
    func testAnImportSaysThatValidationAgainstAKeyboardHappensAtApplyTime() async throws {
        let panels = InMemoryProfileFileIO()
        panels.choose("RanTemper-keymap.json", try KeymapArchiveFixtures.archive().encoded())
        let model = makeModel(storeFiles: InMemoryProfileStoreFiles(), panels: panels)
        await model.load()

        let imported = await model.importProfile()
        XCTAssertNotNil(imported)

        let report = try XCTUnwrap(model.fileReport)
        XCTAssertEqual(report.verdict, .done)
        XCTAssertTrue(
            report.lines.contains(ProfileSectionCopy.importNote),
            "the report repeats the apply-time sentence: \(report.lines)"
        )
        XCTAssertTrue(
            ProfileSectionCopy.importNote.contains("apply the Profile"),
            ProfileSectionCopy.importNote
        )
        XCTAssertTrue(
            ProfileSectionCopy.importNote.contains("Full validation against a keyboard"),
            ProfileSectionCopy.importNote
        )
        XCTAssertTrue(
            ProfileSectionCopy.importPanelMessage.contains("full validation against a keyboard happens when you apply"),
            ProfileSectionCopy.importPanelMessage
        )
    }

    // MARK: - Criterion 4: export, and the round trip

    /// The fourth criterion, end to end through the file layer: exporting a Profile writes the
    /// Profile's own bytes under its own name, and importing those bytes into an empty list
    /// gives **the same Profile**.
    func testAnExportedProfileRoundTripsBackIntoAnIdenticalProfile() async throws {
        let profile = ProfileFixtures.profile(title: "Travel board", icon: .flame, color: .amber)
        let exporterPanels = InMemoryProfileFileIO()
        let model = makeModel(storeFiles: try seededStoreFiles([profile]), panels: exporterPanels)
        await model.load()

        let exported = await model.export(profile)
        XCTAssertTrue(exported)

        XCTAssertEqual(exporterPanels.writes.count, 1)
        let written = try XCTUnwrap(exporterPanels.writes.first)
        XCTAssertEqual(written.suggestedFilename, "Travel-board-profile.json")
        XCTAssertEqual(written.fileExtension, ProfileFile.fileExtension)
        XCTAssertEqual(try Profile(decoding: written.data), profile, "the file is the Profile, envelope and all")
        let report = try XCTUnwrap(model.fileReport)
        XCTAssertEqual(report.verdict, .done)
        XCTAssertTrue(report.headline.contains("Travel-board-profile.json"), report.headline)

        // Back in: an empty store, and the file a person would have on disk.
        let importerPanels = InMemoryProfileFileIO()
        importerPanels.choose(written.suggestedFilename, written.data)
        let importer = makeModel(storeFiles: InMemoryProfileStoreFiles(), panels: importerPanels)
        await importer.load()

        let result = await importer.importProfile()
        let imported = try XCTUnwrap(result)
        XCTAssertEqual(imported, profile, "an exported Profile round-trips into an identical Profile")
        XCTAssertEqual(try imported.encoded(), try profile.encoded(), "byte for byte")
        XCTAssertEqual(importer.state, .ready([profile]))
    }

    /// A dismissed save panel is not an error: nothing was written, nothing is reported, and
    /// the list is untouched.
    func testACancelledExportSaysNothing() async throws {
        let profile = ProfileFixtures.profile()
        let panels = InMemoryProfileFileIO()
        panels.cancelsWrites = true
        let model = makeModel(storeFiles: try seededStoreFiles([profile]), panels: panels)
        await model.load()

        let exported = await model.export(profile)

        XCTAssertFalse(exported)
        XCTAssertNil(model.fileReport, "a dismissal is not a verdict")
        XCTAssertEqual(panels.writes.count, 1, "the panel was asked, and answered nothing")
        XCTAssertEqual(model.state, .ready([profile]), "the list is untouched")
    }

    /// A write that fails is named, and claims nothing about a file.
    func testAFailedExportIsNamed() async throws {
        let profile = ProfileFixtures.profile()
        let panels = InMemoryProfileFileIO()
        panels.shouldWrite = false
        let model = makeModel(storeFiles: try seededStoreFiles([profile]), panels: panels)
        await model.load()

        let exported = await model.export(profile)

        XCTAssertFalse(exported)
        let report = try XCTUnwrap(model.fileReport)
        XCTAssertEqual(report.verdict, .refused)
        XCTAssertTrue(report.headline.contains("not exported"), report.headline)
        XCTAssertTrue(report.lines.joined().contains("disk is full"), report.lines.joined())
    }

    /// A dismissed open panel is not an error either.
    func testACancelledImportSaysNothingAndChangesNothing() async throws {
        let storeFiles = InMemoryProfileStoreFiles()
        let model = makeModel(storeFiles: storeFiles, panels: InMemoryProfileFileIO())
        await model.load()

        let imported = await model.importProfile()

        XCTAssertNil(imported)
        XCTAssertNil(model.fileReport)
        XCTAssertEqual(model.state, .empty)
        XCTAssertNil(storeFiles.bytes(at: try liveURL(model)))
    }

    // MARK: - The store's own rules apply to an import too

    /// The dangerous case, inherited from the store: an unreadable store is never written over.
    /// An import is a write, so it is refused rather than replacing the only copy of whatever
    /// the file holds.
    func testAnImportIntoAnUnreadableStoreIsRefusedAndTheStoreIsLeftAlone() async throws {
        let corrupt = Data("{ this is not a store".utf8)
        let storeFiles = InMemoryProfileStoreFiles()
        let panels = InMemoryProfileFileIO()
        panels.choose("RanTemper-keymap.json", try KeymapArchiveFixtures.archive().encoded())
        let model = makeModel(storeFiles: storeFiles, panels: panels)
        storeFiles.seed(corrupt, at: try liveURL(model))
        await model.load()
        guard case .failed = model.state else {
            return XCTFail("a corrupt store must be presented as a failure, got \(model.state)")
        }

        let imported = await model.importProfile()

        XCTAssertNil(imported)
        XCTAssertEqual(
            storeFiles.bytes(at: try liveURL(model)),
            corrupt,
            "the unreadable store is left exactly as it was"
        )
        let report = try XCTUnwrap(model.fileReport)
        XCTAssertEqual(report.verdict, .refused)
        XCTAssertTrue(report.lines.joined().contains("could not be read"), report.lines.joined())
        guard case .failed = model.state else {
            return XCTFail("the section still has to say the store could not be read, got \(model.state)")
        }
    }

    /// A save that cannot be written says so and changes nothing: the list on screen is still
    /// the list on disk.
    func testAFailedWriteLeavesTheListAsItWas() async throws {
        let storeFiles = InMemoryProfileStoreFiles()
        let panels = InMemoryProfileFileIO()
        panels.choose("RanTemper-keymap.json", try KeymapArchiveFixtures.archive().encoded())
        let model = makeModel(storeFiles: storeFiles, panels: panels)
        await model.load()
        storeFiles.failsWrites = true

        let imported = await model.importProfile()

        XCTAssertNil(imported)
        XCTAssertEqual(model.state, .empty, "nothing was saved, so nothing is listed")
        XCTAssertNotNil(model.saveFailure, "the write's failure is named")
        XCTAssertNil(storeFiles.bytes(at: try liveURL(model)))
    }

    // MARK: - Criterion 5: an offline Profile applies through the same validated path

    /// A document created entirely offline is applied later through the **same** validated path
    /// as any other Profile — no second apply path exists, and nothing offline wrote to a
    /// keyboard.
    ///
    /// The document is a real Synthetic Temper's own export, imported with no session, read back
    /// from the store by a fresh model (what a relaunch builds), and then handed to
    /// `KeymapArchiveTransfer.prepare` — Import's own validation — against a session of that
    /// same keyboard. It is accepted and already matches, which is what "the same path" means.
    func testAProfileImportedOfflineAppliesThroughTheSameValidatedPath() async throws {
        let device = SyntheticDeviceSession(persona: .temper)
        let client = StudioClient(transport: device.clientTransport)
        _ = try await client.getDeviceInfo()
        _ = try await client.getLockState()
        _ = try await client.probeCapabilities()
        let archive = try await KeymapArchiveTransfer.export(using: client)

        // No session in this half: the import is a file and a list.
        let storeFiles = InMemoryProfileStoreFiles()
        let panels = InMemoryProfileFileIO()
        panels.choose("RanTemper-keymap.json", try archive.encoded())
        let offline = makeModel(storeFiles: storeFiles, panels: panels)
        await offline.load()
        let result = await offline.importProfile()
        let imported = try XCTUnwrap(result)

        // A relaunch reads the Profile out of the same store.
        let relaunched = makeModel(storeFiles: storeFiles, panels: InMemoryProfileFileIO())
        await relaunched.load()
        let stored = try XCTUnwrap(relaunched.profiles.first)
        XCTAssertEqual(stored, imported, "the Profile the store holds is the one that was imported")

        // The same keyboard, a new session: Import's own validation accepts it.
        let second = SyntheticDeviceSession(persona: .temper)
        let secondClient = StudioClient(transport: second.clientTransport)
        _ = try await secondClient.getDeviceInfo()
        _ = try await secondClient.getLockState()
        _ = try await secondClient.probeCapabilities()

        let preparation = try await KeymapArchiveTransfer.prepare(stored.document, using: secondClient)

        XCTAssertFalse(preparation.isRefused, "an offline-created Profile is not refused: \(preparation.issues.map(\.summary))")
        XCTAssertTrue(preparation.plan.isEmpty, "this keyboard already matches it, so applying it would write nothing")
        XCTAssertFalse(preparation.summary.isEmpty)
    }
}
