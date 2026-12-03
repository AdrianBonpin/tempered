import SwiftProtobuf
import XCTest
@testable import Tempered

/// Bindings the way the real keyboard reports and writes them: a HID usage that
/// carries its page in the upper bits, `page << 16 | id`
/// (`ZMK_HID_USAGE(0x07, 0x14) = 0x70014` for `&kp Q`).
///
/// Both defects found on the owner's keyboard meet here. `BindingLabelTests`
/// pins the keycap half — `0x7001A` must read `W`, not `0x7001A`. This file pins
/// the Behaviour Picker's half, which is where the spurious "The keyboard
/// refused these parameters." came from:
///
/// - A parameter the key already carries must survive drafting **unchanged**, in
///   the spelling the device used. Clamping `0x70014` against the metadata's
///   bare-id bounds (`keyboard_max` 0xE7, `consumer_max` 0x29C) produced `0x29C`
///   — a number that is not a usage on any page — so "choose the behaviour this
///   key already has" stopped being a no-op and became a write.
/// - That write was then refused by the firmware's own validation
///   (`zmk_behavior_validate_binding` → `validate_hid_usage(ZMK_HID_USAGE_PAGE
///   (0x29C), …)` = page 0, unsupported → `-EINVAL`), which the client correctly
///   reported. The refusal message was right; the write should never have
///   happened.
/// - A write the app *does* need to make must be spelled the way the device
///   spells it, or every key bound from the picker is refused for the same
///   reason.
@MainActor
final class PagePrefixedUsageTests: XCTestCase {
    private struct Fixture {
        let session: SyntheticDeviceSession
        let client: StudioClient
        let model: KeymapModel
    }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// A session over the Synthetic Temper, optionally given a firmware-shaped
    /// keymap and optionally answering one request itself.
    ///
    /// The Synthetic Temper stores whatever binding it is handed — it validates
    /// the behaviour, never the parameter — so two writes are enough to give this
    /// session the keymap a real keyboard reports (`&kp Q` as `0x70014`, `&kp W`
    /// as `0x7001A`) and make everything above it exercise the same code path the
    /// owner's keyboard did.
    private func makeFixture(
        spelling: HIDUsageEncoding = .bare,
        extraBindings: [(position: Int, usage: UInt32)] = [],
        answering answer: (@Sendable (Zmk_Studio_Request) -> Zmk_Studio_Response?)? = nil
    ) async throws -> Fixture {
        let session = SyntheticDeviceSession(persona: .temper)
        let link: any Transport = if let answer {
            InterceptingTransport(wrapping: session.clientTransport, answering: answer)
        } else {
            session.clientTransport
        }
        let client = StudioClient(transport: link, deadlines: SystemDeadlineScheduler())
        _ = try await client.getDeviceInfo()
        _ = try await client.getLockState()
        _ = try await client.probeCapabilities()

        let seeded = spelling == .pagePrefixed
            ? [(0, UInt32(0x70014)), (1, UInt32(0x7001A))] + extraBindings
            : extraBindings
        for (position, usage) in seeded {
            try await client.setLayerBinding(
                layerID: 0,
                keyPosition: Int32(position),
                binding: .with {
                    $0.behaviorID = 0
                    $0.param1 = usage
                    $0.param2 = 0
                }
            )
        }

        let model = KeymapModel()
        await model.load(using: client, behaviours: try await client.sessionBehaviourCatalog())
        guard case .ready = model.state else {
            throw XCTSkip("the canvas did not load: \(model.state)")
        }
        return Fixture(session: session, client: client, model: model)
    }

    /// What the device itself holds at one position — the read-back every write
    /// assertion goes through, so a test is about the keyboard's state and not
    /// about a view model's belief.
    private func deviceBinding(
        _ fixture: Fixture,
        layer layerID: UInt32,
        key position: Int
    ) async throws -> BindingValue {
        let keymap = await fixture.session.device.keymap
        let layer = try XCTUnwrap(keymap.layers.first { $0.id == layerID })
        return BindingValue(layer.bindings[position])
    }

    private func label(
        _ fixture: Fixture,
        key position: Int,
        layer layerID: UInt32 = 0
    ) throws -> KeycapLabel {
        let document = try XCTUnwrap(fixture.model.document)
        let layer = try XCTUnwrap(document.layer(id: layerID))
        return document.label(forKey: position, in: layer)
    }

    // MARK: - Reading the device's spelling

    /// The keymap is the evidence: a keyboard that reports a usage with a page in
    /// it is asked for page-prefixed usages, and one that reports bare ids — the
    /// Synthetic Temper — is asked for bare ids. No version check anywhere.
    func testTheDeviceTellsTheClientHowItSpellsAUsage() async throws {
        let firmware = try await makeFixture(spelling: .pagePrefixed)
        XCTAssertEqual(firmware.model.document?.usageEncoding, .pagePrefixed)
        XCTAssertEqual(try label(firmware, key: 0).primary, "Q", "0x70014 is Q on the keyboard page")
        XCTAssertEqual(try label(firmware, key: 1).primary, "W", "0x7001A is W — HID Usage Tables, page 0x07")

        let synthetic = try await makeFixture()
        XCTAssertEqual(synthetic.model.document?.usageEncoding, .bare)
        XCTAssertEqual(try label(synthetic, key: 0).primary, "Q", "the bare spelling names the same key")
    }

    /// The picker's options are the values the device accepts, so the value the
    /// binding already holds is one of them: `0x70014` must be the `Q` option's
    /// tag, not a value no option matches.
    func testTheOfferedParametersAreSpelledTheWayTheBindingIs() async throws {
        let fixture = try await makeFixture(spelling: .pagePrefixed)
        fixture.model.select(key: 0)

        let draft = try XCTUnwrap(fixture.model.selectedDraft)
        let options = draft.editors[0].options(
            layerIDs: [],
            layerNames: [:],
            usageEncoding: draft.usageEncoding
        )

        XCTAssertTrue(options.contains(BehaviourParameterOption(value: 0x70014, label: "Q")))
        XCTAssertTrue(
            options.contains(BehaviourParameterOption(value: 0x0C00E9, label: "VOL+")),
            "the consumer page is inside `&kp`'s domain, spelled with page 0x0C"
        )
        XCTAssertEqual(options.map(\.value), options.map(\.value).sorted(), "offered in usage order")
        XCTAssertEqual(draft.usageEncoding, .pagePrefixed)
    }

    /// The ticket's headline defect, end to end: the Temper's `&kp K_PP` is
    /// `0x700E8` on the wire, and it used to render as that number on the keycap,
    /// in the footer's tooltip and in the sentence beside it. All three are
    /// asserted here against a device that reports the binding the firmware does.
    func testTheTemperPlayPauseKeyIsNamedOnTheKeycapInTheTooltipAndInTheSentence() async throws {
        let fixture = try await makeFixture(spelling: .pagePrefixed, extraBindings: [(2, 0x700E8)])

        let keycap = try label(fixture, key: 2)
        XCTAssertEqual(keycap.primary, "Play/Pause", "not 0x700E8")
        XCTAssertEqual(keycap.secondary, "KP")
        XCTAssertNil(keycap.technicalDetail, "there is nothing left to explain")

        fixture.model.select(key: 2)
        XCTAssertEqual(fixture.model.selectedPhrase, "Play/Pause", "the sentence beside the keycap")
        XCTAssertEqual(
            fixture.model.selectedKeySummary,
            "Key 2, Play/Pause, KP, Key Press",
            "and the one-line form the footer's tooltip carries"
        )
    }

    // MARK: - Defect B: a re-chosen behaviour is not a write

    /// The regression test for the spurious refusal. Opening the picker on a key
    /// and choosing the behaviour it already carries is a request to move on — not
    /// an edit. Before this fix the draft clamped `0x70014` down to `0x29C`, the
    /// binding then differed from the key's own, and that invented parameter went
    /// to the keyboard, which refused it.
    func testRechoosingTheBehaviourAPagePrefixedKeyAlreadyCarriesWritesNothing() async throws {
        let fixture = try await makeFixture(spelling: .pagePrefixed)
        let before = try await deviceBinding(fixture, layer: 0, key: 0)
        XCTAssertEqual(before, BindingValue(behaviorID: 0, param1: 0x70014, param2: 0))

        fixture.model.select(key: 0)
        XCTAssertEqual(
            fixture.model.selectedDraft?.parameters,
            [0x70014, 0],
            """
            the draft is the binding it started from, not that value clamped into another page \
            (the second cell is the one a binding always carries and this behaviour does not take)
            """
        )

        await fixture.model.assign(behaviourID: 0, using: fixture.client) // already `&kp`

        let after = try await deviceBinding(fixture, layer: 0, key: 0)
        XCTAssertEqual(
            after,
            before,
            "nothing was written, so the key still holds exactly what it held"
        )
        XCTAssertEqual(fixture.model.selectedKey, 1, "choosing the current behaviour advances")
        XCTAssertNil(fixture.model.writeFailure, "and it is not a failure to report")
        XCTAssertFalse(fixture.model.canUndo, "nothing changed, so there is nothing to undo")
    }

    /// A binding the picker *does* write on a page-prefixed device is written in
    /// that device's spelling: `&lt NAV A` must ask for `0x70004`, not `0x04`.
    func testAssigningAKeyOnAPagePrefixedDeviceWritesTheDevicesSpelling() async throws {
        let fixture = try await makeFixture(spelling: .pagePrefixed)

        fixture.model.select(key: 5)
        await fixture.model.assign(behaviourID: 6, using: fixture.client) // Layer Tap

        let written = try await deviceBinding(fixture, layer: 0, key: 5)
        XCTAssertEqual(
            written,
            BindingValue(behaviorID: 6, param1: 0, param2: 0x70004),
            "layer 0 and the keyboard page's first usage, spelled `page << 16 | id`"
        )
        XCTAssertEqual(try label(fixture, key: 5).primary, "A")
        XCTAssertEqual(try label(fixture, key: 5).secondary, "LT KEY")
        XCTAssertNil(fixture.model.writeFailure)
    }

    /// A parameter edit keeps the page the key already had: choosing `A` from the
    /// picker on a `&kp Q` key writes `0x70004` and the keycap reads `A`.
    func testEditingAParameterOnAPagePrefixedDeviceKeepsThePage() async throws {
        let fixture = try await makeFixture(spelling: .pagePrefixed)

        fixture.model.select(key: 0)
        await fixture.model.setParameter(at: 0, to: 0x70004, using: fixture.client)

        let written = try await deviceBinding(fixture, layer: 0, key: 0)
        XCTAssertEqual(
            written,
            BindingValue(behaviorID: 0, param1: 0x70004, param2: 0),
            "the page survived the clamp"
        )
        XCTAssertEqual(try label(fixture, key: 0).primary, "A")
        XCTAssertNil(fixture.model.writeFailure)
    }

    // MARK: - A genuine refusal still says so, and a success still does not

    /// A refusal is the keyboard's own answer, with the protocol's own code — an
    /// enum result, not a transport failure — and the picker shows it, keeps the
    /// selection, and records no undo step. The keycap keeps what the keyboard
    /// holds, because nothing was written.
    func testARefusedWriteShowsTheProtocolsOwnRefusal() async throws {
        let fixture = try await makeFixture(spelling: .pagePrefixed) { request in
            request.isSetLayerBinding
                ? .setLayerBinding(
                    requestID: request.requestID,
                    .setLayerBindingRespInvalidParameters
                )
                : nil
        }
        let before = try await deviceBinding(fixture, layer: 0, key: 2)

        fixture.model.select(key: 2)
        await fixture.model.assign(behaviourID: 3, using: fixture.client) // Momentary Layer

        XCTAssertEqual(
            fixture.model.writeFailure,
            "The keyboard refused these parameters.",
            "the keyboard's INVALID_PARAMETERS reaches the user as its own sentence"
        )
        XCTAssertEqual(fixture.model.selectedKey, 2, "a refused write does not advance")
        XCTAssertFalse(fixture.model.canUndo, "a refused write is not an undo step")
        let after = try await deviceBinding(fixture, layer: 0, key: 2)
        XCTAssertEqual(after, before)
        XCTAssertEqual(try label(fixture, key: 2).primary, "E", "the canvas keeps what the keyboard holds")
    }

    /// And the other half of the same fixture: the same write, accepted, reports
    /// nothing. `writeFailure` stays `nil` unless the keyboard refused something.
    func testAnAcceptedWriteReportsNoFailure() async throws {
        let fixture = try await makeFixture(spelling: .pagePrefixed) { request in
            request.isSetLayerBinding
                ? .setLayerBinding(requestID: request.requestID, .setLayerBindingRespOk)
                : nil
        }

        fixture.model.select(key: 2)
        await fixture.model.assign(behaviourID: 3, using: fixture.client) // Momentary Layer

        XCTAssertNil(fixture.model.writeFailure, "an accepted write has nothing to report")
        XCTAssertEqual(fixture.model.selectedKey, 3, "an accepted write advances")
        XCTAssertTrue(fixture.model.canUndo)
        XCTAssertEqual(try label(fixture, key: 2).primary, "KEY", "a layer binding names its layer")
    }
}
