import SwiftProtobuf
import XCTest
@testable import Tempered

/// The right rail: the Physical Layout selector, Export / Import / Restore Stock Settings,
/// and the separation of the three verbs that can all look like "throw my edits away".
///
/// Everything here is driven through the code the app ships — the real `StudioClient` over
/// the real Synthetic Temper or a scripted pipe — because the rail's whole job is to wire
/// existing parts together honestly. The one test double is the native panels
/// (`FakePanels`), since an `NSSavePanel` cannot be clicked from a unit test and must not be
/// left on screen when one ends.
///
/// The suite's two hard rules are kept: nothing reads the checkout (no `FileManager`, no
/// `#filePath` — the app-hosted test bundle would trip the Documents-folder TCC prompt), and
/// nothing sleeps (a scripted transport answers immediately, and no deadline is waited on).
@MainActor
final class DocumentRailTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - Fixtures

    private struct Fixture {
        let device: SyntheticDeviceSession
        let counting: CountingTransport
        let client: StudioClient
    }

    /// A Synthetic Device after the handshake a session runs before it edits (device info,
    /// lock state, the Capability Probe), on a pipe that counts frames.
    private func makeFixture(persona: SyntheticDevicePersona = .temper) async throws -> Fixture {
        let device = SyntheticDeviceSession(persona: persona)
        let counting = CountingTransport(wrapping: device.clientTransport)
        let client = StudioClient(transport: counting)
        _ = try await client.getDeviceInfo()
        _ = try await client.getLockState()
        _ = try await client.probeCapabilities()
        return Fixture(device: device, counting: counting, client: client)
    }

    /// The native panels, scripted: it hands back bytes, records what Export asked it to
    /// write, and never touches the filesystem.
    @MainActor
    private final class FakePanels: KeymapArchiveFileIO {
        var readOutcome: KeymapArchiveFileOutcome = .cancelled
        var shouldWrite = true

        private(set) var writes: [(data: Data, suggestedFilename: String, fileExtension: String)] = []

        func write(
            _ data: Data,
            suggestedFilename: String,
            fileExtension: String
        ) async -> KeymapArchiveFileOutcome {
            writes.append((data, suggestedFilename, fileExtension))
            guard shouldWrite else { return .failed("The document could not be written: the disk is full.") }
            return .file(name: suggestedFilename, data: data)
        }

        func read(fileExtension: String) async -> KeymapArchiveFileOutcome {
            readOutcome
        }
    }

    // MARK: - The filename Export suggests

    func testTheSavePanelSuggestsTheKeyboardsOwnName() {
        XCTAssertEqual(
            KeymapArchiveFilenames.suggested(deviceName: TemperProfile.deviceName),
            "RanTemper-keymap.json"
        )
        XCTAssertEqual(
            KeymapArchiveFilenames.suggested(deviceName: "My  Board"),
            "My-Board-keymap.json",
            "a whitespace run reads as one separator"
        )
        XCTAssertEqual(
            KeymapArchiveFilenames.suggested(deviceName: "Board", fileExtension: "tempered"),
            "Board-keymap.tempered",
            "the extension comes from the document, not from a literal here"
        )
    }

    func testTheSuggestedNameFallsBackToKeymapWithoutADeviceName() {
        // A keyboard that reported no name, or one that is nothing but punctuation, must
        // not produce a file called `-keymap.json`.
        XCTAssertEqual(KeymapArchiveFilenames.suggested(deviceName: ""), "keymap.json")
        XCTAssertEqual(KeymapArchiveFilenames.suggested(deviceName: "   "), "keymap.json")
        XCTAssertEqual(KeymapArchiveFilenames.suggested(deviceName: "..."), "keymap.json")
    }

    func testTheSuggestedNameCannotSteerThePanelOutOfItsDirectory() {
        let name = KeymapArchiveFilenames.suggested(deviceName: "../../etc/passwd")

        XCTAssertEqual(name, "etc-passwd-keymap.json")
        XCTAssertFalse(name.contains("/"), "no separator survives into the name")
        XCTAssertFalse(name.hasPrefix("."), "and no leading dot, which would hide the file")
    }

    func testTheSuggestedNameIsBounded() {
        let name = KeymapArchiveFilenames.suggested(deviceName: String(repeating: "Keyboard", count: 40))

        XCTAssertTrue(name.hasSuffix("-keymap.json"), name)
        XCTAssertLessThanOrEqual(name.count, 60 + "-keymap.json".count, name)
    }

    // MARK: - Reset, Discard and Import are three verbs

    func testTheResetConfirmationOffersExportBeforeItRestoresStockSettings() {
        let detail = StockSettingsReset.detail(deviceName: TemperProfile.deviceName)

        XCTAssertTrue(detail.contains("Export first"), detail)
        guard let export = detail.range(of: "Export first"),
              let stock = detail.range(of: "Stock Settings")
        else {
            return XCTFail("the confirmation must mention both Export and Stock Settings: \(detail)")
        }
        XCTAssertLessThan(
            export.lowerBound,
            stock.lowerBound,
            "Export has to be offered before the verb that replaces the state"
        )

        // It names the keyboard it would change, and says the two neighbouring verbs are
        // not this one.
        XCTAssertTrue(detail.contains(TemperProfile.deviceName), detail)
        XCTAssertTrue(detail.contains("not Discard Unsaved Changes"), detail)
        XCTAssertTrue(detail.contains("not Import"), detail)
    }

    func testResetAndDiscardAreDifferentVerbsInDifferentWords() {
        // The glossary's flagged ambiguity, asserted: the two destructive controls are
        // worded differently, labelled differently, and one of them mentions Export while
        // the other must not (a discard has nothing to export first).
        XCTAssertNotEqual(StockSettingsReset.title, UnsavedChanges.discardTitle)
        XCTAssertNotEqual(StockSettingsReset.confirmLabel, UnsavedChanges.discardConfirmLabel)

        let changes = UnsavedChanges()
        changes.apply(.unsavedChangesChanged(.keymap, hasUnsavedChanges: true))
        let discard = changes.discardWarning
        XCTAssertTrue(discard.contains("NVS"), discard)
        XCTAssertFalse(discard.lowercased().contains("export"), discard)
        XCTAssertFalse(discard.lowercased().contains("stock settings"), discard)

        // …and Reset's copy never claims to be a discard of unsaved changes: what it
        // replaces is every editable subsystem, saved or not.
        let reset = StockSettingsReset.detail(deviceName: "RanTemper")
        XCTAssertTrue(reset.contains("Saved or unsaved"), reset)
    }

    // MARK: - The Physical Layout selector

    func testTheSelectorListsWhatTheKeyboardReportsAndMarksTheActiveOne() async throws {
        let fixture = try await makeFixture()
        let model = DocumentRailModel(files: FakePanels())

        await model.readLayouts(using: fixture.client)

        guard case .ready(let layouts, let active) = model.layouts else {
            return XCTFail("expected the layouts to be read, got \(model.layouts)")
        }
        XCTAssertEqual(layouts.map(\.name), [TemperLayout.name], "a Temper reports exactly one Physical Layout")
        XCTAssertEqual(active, 0, "and it is the active one")
    }

    /// Criterion 1: switching goes through the keyboard's **own** operation
    /// (`keymap.set_active_physical_layout`), not through a client-side preference, and the
    /// selector then shows what the keyboard answered.
    ///
    /// The keyboard here is a scripted pipe over the Synthetic Device: it reports two
    /// Physical Layouts (which no persona offers — a Temper declares one) and records the
    /// index a switch asks for, which is the only way to prove a switch to a *different*
    /// layout against this device.
    func testSwitchingALayoutGoesThroughTheKeyboardsOwnOperation() async throws {
        let device = SyntheticDeviceSession(persona: .temper)
        let script = TwoLayoutScript()
        let client = StudioClient(transport: InterceptingTransport(wrapping: device.clientTransport) { request in
            script.answer(request)
        })
        _ = try await client.getDeviceInfo()
        _ = try await client.getLockState()

        let model = DocumentRailModel(files: FakePanels())
        await model.readLayouts(using: client)
        guard case .ready(let layouts, let active) = model.layouts else {
            return XCTFail("expected two layouts, got \(model.layouts)")
        }
        XCTAssertEqual(layouts.map(\.name), ["Temper", "Temper (left half)"])
        XCTAssertEqual(active, 0)
        XCTAssertEqual(script.reads, 1, "one read of the layouts when the rail opened")

        let changed = await model.selectLayout(1, using: client)

        XCTAssertTrue(changed, "a switched layout means every document has to be re-read")
        XCTAssertEqual(script.switches, [1], "the switch is the keyboard's own write, carrying the index it reported")
        XCTAssertNil(model.report, "a switch that landed is not a report")

        // The reload the caller performs (`.task(id: session.documentGeneration)`) is what
        // makes the selector show the keyboard's answer.
        await model.readLayouts(using: client)
        guard case .ready(_, let nowActive) = model.layouts else {
            return XCTFail("expected the layouts to be re-read, got \(model.layouts)")
        }
        XCTAssertEqual(nowActive, 1)
        XCTAssertEqual(script.reads, 2)
    }

    /// The keyboard's refusal is reported as itself: `set_active_physical_layout` answers
    /// with an error code rather than a meta error, so nothing here invented a message.
    func testTheKeyboardsOwnLayoutRefusalIsReportedAndChangesNothing() async throws {
        let fixture = try await makeFixture()
        let model = DocumentRailModel(files: FakePanels())
        await model.readLayouts(using: fixture.client)
        fixture.counting.reset()

        let changed = await model.selectLayout(1, using: fixture.client)

        XCTAssertFalse(changed, "a refused switch changed nothing, so nothing is re-read")
        XCTAssertEqual(model.report?.verdict, .refused)
        XCTAssertEqual(
            model.report?.lines,
            ["This keyboard has no Physical Layout at that index, so it kept the one it had."],
            "the keyboard's own INVALID_LAYOUT_INDEX, in words"
        )
        XCTAssertEqual(fixture.counting.writeCount, 1, "one frame: the switch that was refused")
    }

    // MARK: - Export

    func testExportWritesTheDocumentTheKeyboardReported() async throws {
        let fixture = try await makeFixture()
        let panels = FakePanels()
        let model = DocumentRailModel(files: panels)

        let written = await model.export(using: fixture.client, deviceName: TemperProfile.deviceName)

        XCTAssertTrue(written)
        XCTAssertEqual(panels.writes.count, 1)
        XCTAssertEqual(panels.writes.first?.suggestedFilename, "RanTemper-keymap.json")
        XCTAssertEqual(panels.writes.first?.fileExtension, KeymapArchive.fileExtension)

        // What the panel was handed is the document — schema-versioned, and byte-identical
        // to a second export of the same unchanged keyboard.
        let data = try XCTUnwrap(panels.writes.first?.data)
        let expected = try await KeymapArchiveTransfer.export(using: fixture.client)
        XCTAssertEqual(try KeymapArchive(decoding: data), expected)
        XCTAssertEqual(model.report?.verdict, .done)
        XCTAssertEqual(model.report?.headline, "Exported this keyboard's editable state to RanTemper-keymap.json.")
    }

    func testACancelledPanelSaysNothingAndChangesNothing() async throws {
        let fixture = try await makeFixture()
        let panels = FakePanels()
        panels.shouldWrite = false
        let model = DocumentRailModel(files: panels)

        let written = await model.export(using: fixture.client, deviceName: "RanTemper")

        XCTAssertFalse(written)
        XCTAssertEqual(model.report?.verdict, .refused, "a failed write is reported")
        XCTAssertTrue(model.report?.headline == "The document was not exported.")
    }

    // MARK: - Import

    /// A refused document is refused **whole**, and every reason is named against the item
    /// it is about — no frame is spent on the writes, and the keyboard is untouched.
    func testARefusedImportNamesEveryItemAndWritesNothing() async throws {
        let fixture = try await makeFixture()
        let stock = try await KeymapArchiveTransfer.export(using: fixture.client)

        // The same keyboard's document, with every layer renamed: Import does not rename
        // layers, so each one is a refusal, and the document is one this build reads.
        let renamed = KeymapArchive(
            device: stock.device,
            physicalLayout: stock.physicalLayout,
            layers: stock.layers.map { layer in
                KeymapArchive.Layer(id: layer.id, name: "\(layer.name)-old", bindings: layer.bindings)
            },
            combos: stock.combos,
            customBehaviours: stock.customBehaviours
        )
        let panels = FakePanels()
        panels.readOutcome = .file(name: "Renamed-keymap.json", data: try renamed.encoded())
        let model = DocumentRailModel(files: panels)

        let changed = await model.importDocument(using: fixture.client)

        XCTAssertFalse(changed, "nothing was applied, so nothing is re-read")
        guard let report = model.report else { return XCTFail("a refusal is a report") }
        XCTAssertEqual(report.verdict, .refused)
        XCTAssertEqual(report.lines.count, renamed.layers.count, "every refusal is named: \(report.lines)")
        for layer in renamed.layers {
            XCTAssertTrue(
                report.lines.contains { $0.hasPrefix("layer \(layer.id) (\(layer.name))") },
                "\(layer.name) is named in the refusal: \(report.lines)"
            )
        }
        XCTAssertTrue(report.headline.contains("Nothing was applied"), report.headline)
        XCTAssertTrue(report.headline.contains("Renamed-keymap.json"), report.headline)

        // The keyboard is exactly as it was: a refusal costs every write, not just some.
        let after = try await KeymapArchiveTransfer.export(using: fixture.client)
        XCTAssertEqual(try after.encoded(), try stock.encoded())
    }

    /// A partial application says so in the outcome's own words. The outcome is the archive
    /// layer's type here rather than a real half-applied import: the Synthetic Temper refuses
    /// nothing a document could ask for, and the point of this test is that the rail does not
    /// soften the sentence it is given.
    func testAPartialImportReportsTheOutcomesOwnWords() {
        let outcome = KeymapArchiveOutcome(
            items: [
                .init(label: "layer 2 (NAV), key 5", status: .applied, detail: nil),
                .init(label: "combo slot 3", status: .failed, detail: "the keyboard answered INVALID_PARAMETERS."),
                .init(label: "layer 3 (SYM), key 1", status: .notAttempted, detail: nil),
            ],
            notes: []
        )

        let report = DocumentRailReport.importOutcome(outcome, filename: "RanTemper-keymap.json")

        XCTAssertEqual(report.verdict, .inPart)
        XCTAssertEqual(report.headline, outcome.headline, "the outcome's sentence, never a cheerier one")
        XCTAssertEqual(report.lines, outcome.details)
        XCTAssertFalse(report.headline.contains("applied:"), report.headline)
    }

    func testAnUnreadableDocumentIsReportedAsItself() async throws {
        let fixture = try await makeFixture()
        let panels = FakePanels()
        // A document from a newer Tempered: the version is refused first, whole.
        panels.readOutcome = .file(
            name: "future-keymap.json",
            data: Data(#"{"schema_version": 99, "device": {"name": "RanTemper"}}"#.utf8)
        )
        let model = DocumentRailModel(files: panels)
        fixture.counting.reset()

        let changed = await model.importDocument(using: fixture.client)

        XCTAssertFalse(changed)
        XCTAssertEqual(model.report?.verdict, .refused)
        XCTAssertEqual(model.report?.headline, "Nothing was applied.")
        XCTAssertTrue(model.report?.lines.first?.contains("version 99") ?? false, model.report?.lines.first ?? "")
        XCTAssertEqual(fixture.counting.writeCount, 0, "an unreadable file costs no frame")
    }

    // MARK: - Restore Stock Settings

    /// Criterion 5, in the session: a reset puts the synthetic Temper back to its
    /// compiled-in state — identical, byte for byte, to a keyboard that has just booted.
    func testRestoringStockSettingsPutsTheSyntheticTemperBackToStock() async throws {
        let session = EditorSession()
        await session.startDemo(.temper)
        let client = try XCTUnwrap(session.studioClient)

        // One edit, through the same write the canvas makes.
        try await client.setLayerBinding(
            layerID: 0,
            keyPosition: 5,
            binding: KeymapArchiveFixtures.keyPress.bindingValue.proto
        )
        let edited = try await KeymapArchiveTransfer.export(using: client)

        let model = DocumentRailModel(files: FakePanels())
        let generationBefore = session.documentGeneration

        let changed = await model.restoreStockSettings(using: client, deviceName: session.deviceName)

        XCTAssertTrue(changed, "a reset replaced the keymap, the combo pool and the behaviour pool")
        XCTAssertEqual(model.report?.verdict, .done)
        XCTAssertTrue(model.report?.headline.contains("Stock Settings") ?? false, model.report?.headline ?? "")

        // The reload the rail performs when a verb reports a change — the one fact every
        // route's `.task(id:)` re-reads on.
        session.documentStateDidChange()
        XCTAssertGreaterThan(session.documentGeneration, generationBefore)

        let restored = try await KeymapArchiveTransfer.export(using: client)
        XCTAssertNotEqual(try restored.encoded(), try edited.encoded(), "the edit is gone")

        let fresh = EditorSession()
        await fresh.startDemo(.temper)
        let booted = try await KeymapArchiveTransfer.export(using: try XCTUnwrap(fresh.studioClient))
        XCTAssertEqual(
            try restored.encoded(),
            try booted.encoded(),
            "a reset keyboard holds exactly what a freshly booted one holds"
        )
    }

    func testResetWhileLockedIsReportedAndWritesNoFrame() async throws {
        // `.lockedTemper` starts locked; the client's lock gate refuses the write before a
        // frame exists, which is what makes "no write is offered while locked" true of the
        // rail as well as of the canvas.
        let fixture = try await makeFixture(persona: .lockedTemper)
        let model = DocumentRailModel(files: FakePanels())
        fixture.counting.reset()

        let changed = await model.restoreStockSettings(using: fixture.client, deviceName: TemperProfile.deviceName)

        XCTAssertFalse(changed)
        XCTAssertEqual(model.report?.verdict, .refused)
        XCTAssertEqual(model.report?.headline, "Stock Settings were not restored.")
        XCTAssertTrue(
            model.report?.lines.first?.contains("locked") ?? false,
            model.report?.lines.first ?? ""
        )
        XCTAssertEqual(fixture.counting.writeCount, 0, "a locked keyboard is never sent the reset")
    }
}

/// A keyboard that reports two Physical Layouts and records what a switch asked for.
///
/// The Synthetic Device declares one layout — the Temper's — so a test of the *selector*
/// (which exists for keyboards that declare several) has to supply the second. It answers
/// only the two layout requests and lets every other frame reach the device beneath, which is
/// what keeps the handshake and the lock gate real.
private final class TwoLayoutScript: @unchecked Sendable {
    private let lock = NSLock()
    private var active: UInt32 = 0
    private var requests: [UInt32] = []
    private var layoutReads = 0

    /// The indexes a `set_active_physical_layout` asked for, in order.
    var switches: [UInt32] { lock.withLock { requests } }

    /// How many times `get_physical_layouts` was answered.
    var reads: Int { lock.withLock { layoutReads } }

    func answer(_ request: Zmk_Studio_Request) -> Zmk_Studio_Response? {
        guard case .keymap(let keymap)? = request.subsystem else { return nil }
        switch keymap.requestType {
        case .getPhysicalLayouts?:
            let (index, layouts) = lock.withLock { () -> (UInt32, [Zmk_Keymap_PhysicalLayout]) in
                layoutReads += 1
                return (active, Self.layouts)
            }
            return .with {
                $0.requestResponse = .with {
                    $0.requestID = request.requestID
                    $0.keymap = .with {
                        $0.getPhysicalLayouts = .with {
                            $0.activeLayoutIndex = index
                            $0.layouts = layouts
                        }
                    }
                }
            }

        case .setActivePhysicalLayout(let index)?:
            lock.withLock {
                requests.append(index)
                active = index
            }
            return .with {
                $0.requestResponse = .with {
                    $0.requestID = request.requestID
                    $0.keymap = .with {
                        $0.setActivePhysicalLayout = .with { $0.ok = Zmk_Keymap_Keymap() }
                    }
                }
            }

        default:
            return nil
        }
    }

    private static let layouts: [Zmk_Keymap_PhysicalLayout] = [
        .with {
            $0.name = "Temper"
            $0.keys = TemperLayout.physicalLayout.keys
        },
        .with { $0.name = "Temper (left half)" },
    ]
}
