import SwiftProtobuf
import XCTest
@testable import Tempered

/// The canvas's document, loaded from the real Synthetic Device.
///
/// These tests are about what the canvas is handed rather than how it paints:
/// the Temper's own 36-key layout, its seven bound layers by display name, the
/// behaviour descriptions its keycap labels are made of, and — the criterion the
/// ticket words as "stays responsive" — that all of it arrives in **one** round
/// of requests and that a layer change costs none.
@MainActor
final class KeymapCanvasLoadTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// One connected session, plus the transport it talks over so the test can
    /// count Frames.
    private struct Fixture {
        let session: SyntheticDeviceSession
        let counting: CountingTransport
        let client: StudioClient
    }

    private func makeFixture(persona: SyntheticDevicePersona = .temper) async throws -> Fixture {
        let session = SyntheticDeviceSession(persona: persona)
        let counting = CountingTransport(wrapping: session.clientTransport)
        let client = StudioClient(transport: counting, deadlines: SystemDeadlineScheduler())
        _ = try await client.getDeviceInfo()
        _ = try await client.getLockState()
        _ = try await client.probeCapabilities()
        return Fixture(session: session, counting: counting, client: client)
    }

    // MARK: - What the device reports

    /// The canvas's geometry is the Physical Layout the keyboard reported, not a
    /// bundled copy: 36 keys, the declared rotations, and the layout's name.
    func testTheCanvasDrawsTheDevicesOwnPhysicalLayout() async throws {
        let fixture = try await makeFixture()
        let document = try await KeymapLoader.load(using: fixture.client)

        XCTAssertEqual(document.layoutName, "Default Layout")
        XCTAssertEqual(document.geometry.keycaps.count, 36, "the Temper's 36 key positions")
        XCTAssertEqual(document.geometry.keycaps.map(\.position), Array(0..<36))

        let rotated = document.geometry.keycaps.filter { $0.rotationDegrees != 0 }
        XCTAssertEqual(rotated.map(\.position), [31, 32, 33, 34], "only the thumb fan rotates")
        XCTAssertEqual(
            rotated.map(\.rotationDegrees),
            [15, 30, -30, -15],
            "centi-degrees 1500/3000/-3000/-1500, converted exactly"
        )
        XCTAssertEqual(rotated.map(\.rotationOrigin), [
            CGPoint(x: 4.29, y: 4.22),
            CGPoint(x: 5.43, y: 4.40),
            CGPoint(x: 8.50, y: 4.40),
            CGPoint(x: 9.64, y: 4.22),
        ])
    }

    /// The layer strip's contents: the seven bound layers, by the display name
    /// the device reports, addressed by their own `layer_id` rather than by their
    /// position in the list.
    func testTheLayerStripListsTheBoundLayersByDisplayName() async throws {
        let fixture = try await makeFixture()
        let document = try await KeymapLoader.load(using: fixture.client)

        XCTAssertEqual(document.layers.map(\.id), [0, 1, 2, 3, 4, 5, 6])
        XCTAssertEqual(document.layers.map(\.displayName), ["KEY", "CTL", "NAV", "NUM", "FUN", "FPS", "FRG"])
        XCTAssertEqual(
            document.availableLayers, 4,
            "the four Reserved Layers the firmware declares and has not bound"
        )
        XCTAssertEqual(
            document.layers.map(\.bindings.count), Array(repeating: 36, count: 7),
            "one binding per key position, on every layer"
        )
    }

    /// The behaviours behind the labels: every id the device lists is described,
    /// with the parameter kinds its own metadata declares.
    func testEveryReportedBehaviourIsDescribedFromItsMetadata() async throws {
        let fixture = try await makeFixture()
        let document = try await KeymapLoader.load(using: fixture.client)

        XCTAssertEqual(document.behaviours.count, 15, "the Temper's built-in behaviour table")

        XCTAssertEqual(document.behaviours[0]?.displayName, "Key Press")
        XCTAssertEqual(document.behaviours[0]?.parameterKinds, [.usage])

        XCTAssertEqual(document.behaviours[7]?.displayName, "Mod Tap")
        XCTAssertEqual(document.behaviours[7]?.parameterKinds, [.usage, .usage])

        XCTAssertEqual(document.behaviours[6]?.displayName, "Layer Tap")
        XCTAssertEqual(document.behaviours[6]?.parameterKinds, [.layer, .usage])

        XCTAssertEqual(document.behaviours[3]?.displayName, "Momentary Layer")
        XCTAssertEqual(document.behaviours[3]?.parameterKinds, [.layer])

        XCTAssertEqual(document.behaviours[12]?.displayName, "Studio Unlock")
        XCTAssertEqual(document.behaviours[12]?.parameterKinds, [], "no binding cells at all")
    }

    /// The keycaps on the base layer: a plain key, a home-row mod-tap, a
    /// layer-tap on a thumb, and — a label that only works because the layer
    /// names were loaded too — the layer-tap's layer by name.
    func testKeycapLabelsComeFromTheReportedBindings() async throws {
        let fixture = try await makeFixture()
        // The text convention, because this test is about *which* names the labels
        // are made of; the three conventions' own spellings are
        // `ModifierDisplayTests`' business (`ModifierDisplay`).
        let document = try await KeymapLoader.load(using: fixture.client, modifierDisplay: .text)
        let base = try XCTUnwrap(document.layer(id: 0))

        XCTAssertEqual(document.label(forKey: 0, in: base).primary, "Q")
        XCTAssertEqual(document.label(forKey: 10, in: base).secondary, "MT LGUI")
        XCTAssertEqual(document.label(forKey: 10, in: base).primary, "A")
        XCTAssertEqual(document.label(forKey: 30, in: base).secondary, "LT CTL")
        XCTAssertEqual(document.label(forKey: 30, in: base).primary, "ESC")

        // A layer with a parameterless behaviour: the unlock key lives on CTL and
        // NAV, and says so.
        let control = try XCTUnwrap(document.layer(id: 1))
        XCTAssertEqual(document.label(forKey: 0, in: control).primary, "STUDIO UNLOCK")
        XCTAssertEqual(document.label(forKey: 5, in: control).primary, "OUTPUT SELECTION")
        XCTAssertEqual(document.label(forKey: 5, in: control).secondary, "0")
    }

    /// The Bluetooth keys on the CTL layer — the device's own `&bt` bindings, read from the
    /// device's own metadata.
    ///
    /// `&bt` reports **two** alternative parameter shapes, and the keys here hold both: key 6
    /// is `BT_CLR`, one cell, and keys 7–9 are `BT_SEL 0/1/2`, a command and a profile. A
    /// label drawn from the behaviour's default shape saw one number cell, so all three of
    /// those keys read `BLUETOOTH` over `3` — three different bindings, one label, and the
    /// profile they hold gone from the canvas. `BindingLabelTests` pins the rule against the
    /// firmware's answer; this pins the canvas the Synthetic Temper draws, so a regression
    /// here is a keycap a person can see.
    func testTheBluetoothKeysOnTheControlLayerReadAsTheirOwnProfiles() async throws {
        let fixture = try await makeFixture()
        let document = try await KeymapLoader.load(using: fixture.client)
        let control = try XCTUnwrap(document.layer(id: 1))

        XCTAssertEqual(document.label(forKey: 6, in: control).primary, "BLUETOOTH")
        XCTAssertEqual(
            document.label(forKey: 6, in: control).secondary, "0",
            "`BT_CLR` takes no profile, so the keycap says the command alone"
        )

        let selections = (7...9).map { document.label(forKey: $0, in: control) }
        XCTAssertEqual(
            selections.map(\.primary),
            ["BLUETOOTH", "BLUETOOTH", "BLUETOOTH"],
            "each of them still names the behaviour"
        )
        XCTAssertEqual(
            selections.map(\.secondary),
            ["3 0", "3 1", "3 2"],
            "and each carries the profile its binding holds, so no two keys read alike"
        )
    }

    // MARK: - One load, then redraws

    /// The load is a bounded, one-time round of requests: the Physical Layouts,
    /// the keymap, the behaviour list, then one description per listed behaviour.
    ///
    /// That is the whole "stays responsive at any layer count" argument: eleven
    /// declared layers (seven bound, four reserved) cost exactly the same as one.
    func testLoadingIssuesOneBoundedRoundOfRequests() async throws {
        let fixture = try await makeFixture()
        fixture.counting.reset()

        let document = try await KeymapLoader.load(using: fixture.client)

        // 1 layouts + 1 keymap + 1 behaviour list + one details request per
        // behaviour (15 on a Temper).
        XCTAssertEqual(fixture.counting.writeCount, 18)
        XCTAssertEqual(fixture.counting.writeCount, 3 + document.behaviours.count)
    }

    /// Selecting a layer — every layer, in turn — and selecting a key cost
    /// nothing on the wire: the canvas redraws from the document it already has.
    func testSelectingLayersAndKeysIssuesNoRequests() async throws {
        let fixture = try await makeFixture()

        let model = KeymapModel()
        await model.load(using: fixture.client, behaviours: try await fixture.client.sessionBehaviourCatalog())

        let requestsAfterLoad = fixture.counting.writeCount
        XCTAssertEqual(
            model.activeLayerID, 0,
            "a fresh canvas lands on the first layer, which is the base layer"
        )

        for layerID in UInt32(0)..<7 {
            model.select(layerID: layerID)
            XCTAssertEqual(model.activeLayerID, layerID)
        }
        model.select(key: 0)
        model.select(key: 31)
        model.select(key: nil)
        model.select(layerID: 2)

        XCTAssertEqual(
            fixture.counting.writeCount, requestsAfterLoad,
            "a layer change is a redraw, not a reload: no request may be issued"
        )
        XCTAssertEqual(model.activeLayer?.displayName, "NAV")
    }

    /// Ticket 08's setting, end to end inside the editor: the canvas renders the
    /// convention it is loaded with, a change re-renders the document in hand —
    /// keycap label, spoken binding and sentence together — and costs no request
    /// on the wire at all.
    func testTheModifierConventionReachesTheCanvasAndCostsNoRequest() async throws {
        let fixture = try await makeFixture()
        let model = KeymapModel()
        await model.load(
            using: fixture.client,
            behaviours: try await fixture.client.sessionBehaviourCatalog(),
            modifierDisplay: .text
        )
        model.select(key: 10)

        XCTAssertEqual(model.selectedKeySummary, "Key 10, A, MT LGUI, Mod Tap")
        XCTAssertEqual(model.selectedPhrase, "Mod Tap: Hold = Left GUI, Tap = A")

        let requestsAfterLoad = fixture.counting.writeCount
        model.applyModifierDisplay(.macOS)

        XCTAssertEqual(
            model.selectedKeySummary, "Key 10, A, MT ⌘, Mod Tap",
            "one setting relabels the keycap and its spoken form"
        )
        XCTAssertEqual(
            model.selectedPhrase, "Mod Tap: Hold = ⌘, Tap = A",
            "and the sentence beside it reads the same convention"
        )
        XCTAssertEqual(
            fixture.counting.writeCount, requestsAfterLoad,
            "a relabel is a redraw: the device said nothing new, so nothing is asked"
        )

        model.applyModifierDisplay(.windows)
        XCTAssertEqual(model.selectedKeySummary, "Key 10, A, MT ⊞, Mod Tap")
    }

    /// Selecting a layer the keymap does not have is ignored rather than
    /// selected into a blank canvas, and selecting a key outside the layout is
    /// ignored rather than remembered.
    func testSelectionsOutsideTheDocumentAreIgnored() async throws {
        let fixture = try await makeFixture()
        let model = KeymapModel()
        await model.load(using: fixture.client, behaviours: try await fixture.client.sessionBehaviourCatalog())

        model.select(layerID: 99)
        XCTAssertEqual(model.activeLayerID, 0)

        model.select(key: 99)
        XCTAssertNil(model.selectedKey)
    }

    /// The canvas's states: loading, then ready with a document. A failure is the
    /// third state, and it carries a sentence rather than an empty pane.
    func testTheCanvasLoadsIntoAReadyDocument() async throws {
        let fixture = try await makeFixture()
        let model = KeymapModel()

        XCTAssertEqual(model.state, .loading, "a fresh canvas has nothing to draw yet")

        await model.load(using: fixture.client, behaviours: try await fixture.client.sessionBehaviourCatalog())

        guard case .ready(let document) = model.state else {
            return XCTFail("expected a ready document, got \(model.state)")
        }
        XCTAssertEqual(document.geometry.keycaps.count, 36)
        XCTAssertEqual(model.activeLayer?.displayName, "KEY")
        XCTAssertEqual(model.document?.layers.count, 7)
        XCTAssertNil(model.selectedKeySummary, "nothing is selected until a key is clicked")

        model.select(key: 0)
        XCTAssertEqual(model.selectedKeySummary, "Key 0, Q, KP, Key Press")
    }

    /// The stock-ZMK persona answers the same keymap reads — the canvas is the
    /// one route every keyboard has — and its behaviour table is the same
    /// built-in one.
    func testTheCanvasWorksOnAStockKeyboardToo() async throws {
        let fixture = try await makeFixture(persona: .stockUpstream)
        let document = try await KeymapLoader.load(using: fixture.client)

        XCTAssertEqual(document.geometry.keycaps.count, 36)
        XCTAssertEqual(document.layers.count, 7)
        XCTAssertEqual(document.behaviours.count, 15)
    }

    /// A behaviour list the device refuses no longer fails the canvas: the
    /// geometry and the keymap are what a canvas cannot do without.
    func testAMissingBehaviourListDegradesToIDLabels() async throws {
        let document = KeymapDocument(
            layers: [
                KeymapLayer(
                    id: 0,
                    name: "KEY",
                    bindings: [BindingValue(behaviorID: 0, param1: 0x14, param2: 0)]
                )
            ],
            availableLayers: 0,
            maxLayerNameLength: 32,
            layoutName: "Default Layout",
            geometry: KeymapGeometry(keys: []),
            behaviours: [:],
            modifierDisplay: .appDefault
        )

        let layer = try XCTUnwrap(document.layers.first)
        XCTAssertEqual(document.label(forKey: 0, in: layer).primary, "#0")
        XCTAssertEqual(
            document.label(forKey: 3, in: layer).primary, "—",
            "a position with no binding says so rather than crashing"
        )
    }
}
