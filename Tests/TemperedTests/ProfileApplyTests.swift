import XCTest
@testable import Tempered

/// Applying a **Profile**: the ticket's whole path, against the real Synthetic Device and
/// the real client — load the Profile's stored payload, refuse it offline if it is not
/// self-consistent, validate the whole of it against the keyboard in front of you, write it
/// through Import's own applier, and end in the **Unsaved Changes** flow.
///
/// Every assertion is about one of the ticket's six criteria. The two facts these tests are
/// built to make impossible are the ones the spec names as non-negotiable: a silent partial
/// application, and a Profile that quietly becomes the keyboard's state (nothing is written
/// to NVS, and no Profile is recorded as active).
@MainActor
final class ProfileApplyTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - Fixtures

    /// A keyboard mid-session: the handshake a real session runs, over an in-process pipe.
    private func connect(persona: SyntheticDevicePersona = .temper) async throws
        -> SyntheticDeviceHarness
    {
        let harness = SyntheticDeviceHarness(persona: persona)
        try await harness.connect()
        return harness
    }

    /// `&none` — the binding a claimed-but-unwritten key carries, and the one these tests
    /// write to prove an apply reached the wire.
    private var none: KeymapArchive.Binding {
        KeymapArchive.Binding(
            behaviorID: Int32(TemperBehaviour.none.localID),
            param1: 0,
            param2: 0
        )
    }

    /// What Export would write for the keyboard right now.
    private func document(_ harness: SyntheticDeviceHarness) async throws -> KeymapArchive {
        try await KeymapArchiveTransfer.export(using: harness.client)
    }

    /// The name the keyboard reported in `core.get_device_info` — what an apply's copy and a
    /// Profile's `origin_device` both use.
    private func name(of harness: SyntheticDeviceHarness) async -> String {
        await harness.session.device.persona.reportedName
    }

    /// A Temper a person has edited: one combo in slot 0 and one key changed — state a
    /// stock keyboard cannot hold.
    private func editSomething(_ harness: SyntheticDeviceHarness) async throws {
        try await harness.client.setLayerBinding(
            layerID: 0,
            keyPosition: 5,
            binding: none.bindingValue.proto
        )
        _ = try await harness.client.setCombo(
            index: 0,
            combo: KeymapArchiveFixtures.combo(index: 0, keyPositions: [0, 1]).comboValue.proto
        )
    }

    /// Every `save_changes` request the device has received, whichever subsystem asked for
    /// it. The one request an apply must never send: a Profile is RAM input, and NVS is the
    /// person's to write (`KeymapArchiveTransfer` never saves, and neither may this).
    private func saveRequests(_ harness: SyntheticDeviceHarness) async -> Int {
        let log = await harness.session.device.requestLog
        return log.filter { request in
            switch request.subsystem {
            case .keymap(let keymap): keymap.saveChanges
            case .combos(let combos): combos.saveChanges
            case .behaviors(let behaviors): behaviors.saveChanges
            default: false
            }
        }.count
    }

    /// Whether any subsystem reports Unsaved Changes to the client right now.
    ///
    /// A subsystem a keyboard does not implement answers `RPC_NOT_FOUND`, which is not an
    /// unsaved change: a refusal on this axis is "nothing to save here", exactly as the
    /// Capability Probe reads it.
    private func hasUnsavedChanges(_ harness: SyntheticDeviceHarness) async -> Bool {
        for subsystem in StudioSubsystem.allCases {
            if (try? await harness.client.hasUnsavedChanges(subsystem)) == true { return true }
        }
        return false
    }

    // MARK: - Criterion 1: applied through Import's path, and unsaved

    /// A Profile is applied by the same applier Import uses, item by item, so the keyboard
    /// ends holding exactly the Profile's document — and nothing is saved: the writes are in
    /// RAM, the keyboard announces **Unsaved Changes**, and Save is the only thing that
    /// reaches NVS.
    func testApplyingAProfileWritesThroughTheImportApplierAndStaysUnsaved() async throws {
        let source = try await connect()
        try await editSomething(source)
        let profile = ProfileFixtures.profile(
            originDeviceName: await name(of: source),
            document: try await document(source)
        )

        let target = try await connect()
        let model = ProfileApplyModel()

        let didChange = await model.apply(
            profile,
            using: target.client,
            deviceName: await name(of: target)
        )

        XCTAssertTrue(didChange, "the Profile described state this keyboard did not hold")
        XCTAssertEqual(model.report?.verdict, .applied, model.report?.headline ?? "no report")
        let applied = try await document(target)
        XCTAssertEqual(
            try applied.encoded(),
            try profile.document.encoded(),
            "an apply is Import's writes: the keyboard now holds the Profile's document"
        )
        let isUnsaved = await hasUnsavedChanges(target)
        XCTAssertTrue(
            isUnsaved,
            "the writes are in RAM and the keyboard says so — nothing reached NVS"
        )
        let saves = await saveRequests(target)
        XCTAssertEqual(
            saves, 0,
            "an apply never calls save_changes: Save is the person's, in the Unsaved Changes bar"
        )
    }

    /// A Profile the keyboard already matches writes nothing and says exactly that. The
    /// report is the outcome's own sentence, not a cheerier one written here.
    func testAProfileTheKeyboardAlreadyMatchesWritesNothingAndSaysSo() async throws {
        let harness = try await connect()
        let profile = ProfileFixtures.profile(
            originDeviceName: await name(of: harness),
            document: try await document(harness)
        )
        let model = ProfileApplyModel()

        let didChange = await model.apply(
            profile,
            using: harness.client,
            deviceName: await name(of: harness)
        )

        XCTAssertFalse(didChange, "nothing needed writing")
        XCTAssertEqual(model.report?.verdict, .applied)
        XCTAssertTrue(
            model.report?.headline.contains("already matched") == true,
            model.report?.headline ?? "no report"
        )
        let isUnsaved = await hasUnsavedChanges(harness)
        XCTAssertFalse(isUnsaved, "a no-op apply changes nothing")
    }

    // MARK: - Criterion 2: refused whole, with named reasons, keyboard untouched

    /// The document a fork keyboard writes demands surface a stock keyboard does not have.
    /// The Profile is refused **whole**, every reason is named against the item it is about,
    /// and not one write reaches the keyboard.
    func testARefusedProfileNamesEveryReasonAndLeavesTheKeyboardAlone() async throws {
        let source = try await connect()
        try await editSomething(source)
        let profile = ProfileFixtures.profile(
            originDeviceName: await name(of: source),
            document: try await document(source)
        )

        let target = try await connect(persona: .stockUpstream)
        let before = try await document(target)
        let model = ProfileApplyModel()

        let didChange = await model.apply(
            profile,
            using: target.client,
            deviceName: await name(of: target)
        )

        XCTAssertFalse(didChange)
        XCTAssertEqual(model.report?.verdict, .refused)
        XCTAssertTrue(
            model.report?.headline.contains("Nothing was applied") == true,
            model.report?.headline ?? "no report"
        )
        let lines = (model.report?.lines ?? []).joined(separator: "\n")
        XCTAssertTrue(lines.contains("combo slot 0"), lines)
        XCTAssertTrue(lines.contains("does not implement combos"), lines)
        let untouched = try await document(target)
        XCTAssertEqual(
            try untouched.encoded(),
            try before.encoded(),
            "the keyboard is exactly as it was: no write, no half-application"
        )
        let isUnsaved = await hasUnsavedChanges(target)
        XCTAssertFalse(isUnsaved, "and nothing is waiting to be saved")
    }

    /// The same refusal, but the reasons are the document's own: a payload that lists one
    /// layer twice is refused before the keyboard is read at all — no frame is spent asking.
    func testAStructurallyInvalidProfileIsRefusedBeforeTheKeyboardIsAsked()
        async throws
    {
        let harness = try await connect()
        let layer = KeymapArchiveFixtures.layer(id: 0, name: "KEY")
        let profile = ProfileFixtures.profile(
            originDeviceName: await name(of: harness),
            document: KeymapArchiveFixtures.archive(layers: [layer, layer])
        )
        let framesBefore = await harness.session.device.requestLog.count
        let model = ProfileApplyModel()

        let didChange = await model.apply(
            profile,
            using: harness.client,
            deviceName: await name(of: harness)
        )

        XCTAssertFalse(didChange)
        XCTAssertEqual(model.report?.verdict, .refused)
        XCTAssertTrue(
            model.report?.lines.joined(separator: "\n").contains("layer 0 (KEY)") == true,
            model.report?.lines.joined(separator: "\n") ?? "no lines"
        )
        let framesAfter = await harness.session.device.requestLog.count
        XCTAssertEqual(
            framesAfter, framesBefore,
            "a document that is not self-consistent is refused without asking the keyboard anything"
        )
    }

    // MARK: - Criterion 3: a Profile from another keyboard

    /// A Profile taken from one keyboard and applied to another either fits or refuses —
    /// and either way the copy says which, naming both keyboards.
    func testAProfileFromAnotherKeyboardAppliesCleanlyAndTheCopySaysSo() async throws {
        let source = try await connect()
        try await editSomething(source)
        let profile = ProfileFixtures.profile(
            originDeviceName: "Lucky65",
            document: try await document(source)
        )

        let target = try await connect()
        let model = ProfileApplyModel()

        let didChange = await model.apply(
            profile,
            using: target.client,
            deviceName: await name(of: target)
        )

        XCTAssertTrue(didChange, "a profile from another keyboard may still fit this one")
        XCTAssertEqual(model.report?.verdict, .applied)
        let lines = (model.report?.lines ?? []).joined(separator: "\n")
        XCTAssertTrue(lines.contains("Lucky65"), "the copy names where it came from: \(lines)")
        let connected = await name(of: target)
        XCTAssertTrue(lines.contains(connected), "and the keyboard it was applied to")
        XCTAssertTrue(
            lines.contains("fit"),
            "and says that it did fit, rather than leaving the difference unexplained: \(lines)"
        )
    }

    /// The negative half of the same rule: it does not fit, so it refuses with named
    /// reasons — never a silent partial apply — and the copy names both keyboards.
    func testAProfileFromAnotherKeyboardThatDoesNotFitRefusesAndNamesBoth() async throws {
        let source = try await connect()
        try await editSomething(source)
        let profile = ProfileFixtures.profile(
            originDeviceName: await name(of: source),
            document: try await document(source)
        )

        let target = try await connect(persona: .otherKeyboard)
        let before = try await document(target)
        let model = ProfileApplyModel()

        let didChange = await model.apply(
            profile,
            using: target.client,
            deviceName: await name(of: target)
        )

        XCTAssertFalse(didChange)
        XCTAssertEqual(model.report?.verdict, .refused)
        let headline = model.report?.headline ?? "no report"
        XCTAssertTrue(headline.contains("Nothing was applied"), headline)
        let origin = await name(of: source)
        let connected = await name(of: target)
        XCTAssertTrue(headline.contains(origin), "names the origin: \(headline)")
        XCTAssertTrue(headline.contains(connected), "and the connected keyboard: \(headline)")
        let untouched = try await document(target)
        XCTAssertEqual(
            try untouched.encoded(),
            try before.encoded(),
            "a mismatch is a refusal, not a partial apply"
        )
    }

    // MARK: - Criterion 4: applying over Unsaved Changes confirms first

    /// Asking to apply while the keyboard holds unsaved changes does not write: it raises a
    /// confirmation that names the Profile and what it would overwrite. Nothing is sent.
    func testApplyingOverUnsavedChangesConfirmsFirstAndNamesWhatItOverwrites() async throws {
        let source = try await connect()
        try await editSomething(source)
        let profile = ProfileFixtures.profile(
            originDeviceName: await name(of: source),
            document: try await document(source)
        )

        let target = try await connect()
        let before = try await document(target)
        let model = ProfileApplyModel()

        let mayApplyNow = model.requestApply(
            profile,
            overUnsavedChanges: "the keymap and combos"
        )

        XCTAssertFalse(mayApplyNow, "a keyboard with unsaved changes is asked about first")
        XCTAssertTrue(model.isConfirming)
        let confirmation = try XCTUnwrap(model.confirmation)
        XCTAssertTrue(
            confirmation.title.contains(profile.title),
            "the confirmation names the Profile: \(confirmation.title)"
        )
        XCTAssertTrue(
            confirmation.detail.contains("the keymap and combos"),
            "and names what it would overwrite: \(confirmation.detail)"
        )
        XCTAssertNil(model.report, "nothing ran, so there is nothing to report")
        let untouched = try await document(target)
        XCTAssertEqual(
            try untouched.encoded(),
            try before.encoded(),
            "a confirmation writes nothing"
        )
    }

    /// A clean keyboard is not asked about: the same click applies at once.
    func testAProfileAppliesWithoutAConfirmationWhenNothingIsUnsaved() async throws {
        let source = try await connect()
        try await editSomething(source)
        let profile = ProfileFixtures.profile(
            originDeviceName: await name(of: source),
            document: try await document(source)
        )
        let target = try await connect()
        let model = ProfileApplyModel()

        XCTAssertTrue(
            model.requestApply(profile, overUnsavedChanges: nil),
            "no unsaved changes means nothing to ask about"
        )
        XCTAssertFalse(model.isConfirming)
        XCTAssertNil(model.confirmation)
    }

    /// Cancelling the confirmation writes nothing and forgets the request.
    func testCancellingTheConfirmationWritesNothing() async throws {
        let source = try await connect()
        try await editSomething(source)
        let profile = ProfileFixtures.profile(
            originDeviceName: await name(of: source),
            document: try await document(source)
        )
        let target = try await connect()
        let before = try await document(target)
        let model = ProfileApplyModel()

        _ = model.requestApply(profile, overUnsavedChanges: "the keymap")
        model.dismissConfirmation()

        XCTAssertFalse(model.isConfirming)
        XCTAssertNil(model.confirmation)
        XCTAssertNil(model.report)
        let untouched = try await document(target)
        XCTAssertEqual(try untouched.encoded(), try before.encoded())
    }

    /// Confirming applies through the same path the plain click uses.
    func testConfirmingTheConfirmationAppliesThroughTheSamePath() async throws {
        let source = try await connect()
        try await editSomething(source)
        let profile = ProfileFixtures.profile(
            originDeviceName: await name(of: source),
            document: try await document(source)
        )
        let target = try await connect()
        let model = ProfileApplyModel()

        _ = model.requestApply(profile, overUnsavedChanges: "the keymap")
        let didChange = await model.confirm(
            using: target.client,
            deviceName: await name(of: target)
        )

        XCTAssertTrue(didChange)
        XCTAssertFalse(model.isConfirming, "the confirmation is spent")
        XCTAssertEqual(model.report?.verdict, .applied, model.report?.headline ?? "no report")
        let applied = try await document(target)
        XCTAssertEqual(try applied.encoded(), try profile.document.encoded())
    }

    // MARK: - Criterion 6: not undoable as a unit

    /// The canvas's undo history is binding edits and nothing else. An apply is not one
    /// undoable step: it adds no entry, and ⌘Z after one still walks back the last binding a
    /// person assigned — it does not un-apply the Profile.
    func testApplyingAProfileAddsNothingToTheUndoStack() async throws {
        let harness = try await connect()
        let held = try await document(harness).layers[0].bindings[5]
        let read = await BehaviourMetadataLoader.read(using: harness.client)
        let canvas = KeymapModel()
        await canvas.load(using: harness.client, behaviours: try XCTUnwrap(try read.get()))
        canvas.select(layerID: 0)
        canvas.select(key: 5)
        await canvas.assign(behaviourID: UInt32(TemperBehaviour.none.localID), using: harness.client)
        XCTAssertEqual(
            canvas.undoStack.undoable.map(\.position),
            [5],
            "the person's one binding edit is the history"
        )

        // A Profile that writes a *different* key: the two histories are separate, so the
        // difference is visible in what ⌘Z would do.
        var layers = try await document(harness).layers
        layers[0] = KeymapArchive.Layer(
            id: 0,
            name: layers[0].name,
            bindings: layers[0].bindings.enumerated().map { position, binding in
                position == 6 ? self.none : binding
            }
        )
        let profile = ProfileFixtures.profile(
            originDeviceName: await name(of: harness),
            document: KeymapArchiveFixtures.archive(layers: layers)
        )

        let model = ProfileApplyModel()
        let didChange = await model.apply(
            profile,
            using: harness.client,
            deviceName: await name(of: harness)
        )
        XCTAssertTrue(didChange)

        XCTAssertEqual(
            canvas.undoStack.undoable.map(\.position),
            [5],
            "an apply is not one undoable step: the binding-edit history is untouched"
        )

        await canvas.undo(using: harness.client)
        let after = try await document(harness)
        XCTAssertEqual(
            after.layers[0].bindings[5],
            held,
            "⌘Z wrote the prior binding back — the binding edit, not the Profile"
        )
        XCTAssertEqual(
            after.layers[0].bindings[6].behaviorID,
            Int32(TemperBehaviour.none.localID),
            "and the Profile's write at another key stays: there is no unit undo to spend"
        )
    }

    // MARK: - The copy says what a person needs to know

    /// Every profile's apply report carries the sentence about undo, because that is the
    /// one thing an Import-shaped verb surprises people with.
    func testTheAppliedReportSaysAnApplyIsNotOneUndoableStep() async throws {
        let source = try await connect()
        try await editSomething(source)
        let profile = ProfileFixtures.profile(
            originDeviceName: await name(of: source),
            document: try await document(source)
        )
        let target = try await connect()
        let model = ProfileApplyModel()

        _ = await model.apply(profile, using: target.client, deviceName: await name(of: target))

        let lines = (model.report?.lines ?? []).joined(separator: "\n")
        XCTAssertTrue(lines.contains("undo"), "the report says undo is binding edits only: \(lines)")
        XCTAssertTrue(
            lines.contains("Discard Unsaved Changes"),
            "and names the verb that does put the keyboard back: \(lines)"
        )
    }
}

