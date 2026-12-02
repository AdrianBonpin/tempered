import Foundation
import SwiftProtobuf
import XCTest
@testable import Tempered

/// The Behaviours route's half of the page-prefixed-usage defect that
/// `PagePrefixedUsageTests` pins for the keycap canvas and the Behaviour Picker.
///
/// Real firmware spells a HID usage `page << 16 | id`
/// (`ZMK_HID_USAGE(0x07, 0x14) = 0x70014` for `&kp Q`); the Synthetic Temper
/// spells it as the bare id (`0x14`). `ConfigValue` carries a `hid_usage`
/// variant, and its number arrives in whichever spelling the device uses, so a
/// route that reads usages has to decode the page rather than treat the number
/// as an id — and must never clamp it against another page's maximum, which is
/// what turned `0x70014` into `0x29C`, a value the firmware's own
/// `validate_hid_usage` refuses as page 0.
///
/// What this file pins, for the Behaviours route:
///
/// - a reported `hid_usage` is a value the client **understands**: it is named by
///   the same decoder the keycaps and the picker use (`HIDUsageName.short`), not
///   bucketed as `.unrecognised` and drawn as a dash;
/// - both spellings name the same key, so Demo Mode does not regress;
/// - a usage with no name is the hex of the value the device sent, page prefix
///   and all — never the dash an unknown *type* gets;
/// - the route has no clamp and no write for a usage, and the one place a usage
///   could travel — `BehaviourFieldValue.proto` — carries the number exactly as
///   the device sent it;
/// - the sub-binding panel and its note are untouched.
@MainActor
final class BehaviourUsageValueTests: XCTestCase {
    // MARK: - Fixtures

    /// A claimed hold-tap as `get_custom_behaviors` reports it, plus one field
    /// that carries a HID usage.
    ///
    /// The field is invented on purpose: no pooled behaviour on the Synthetic
    /// Temper reports a `ConfigValue.hid_usage` today, so the route's decode can
    /// only be exercised by reporting one — in the spelling real firmware uses,
    /// `0x70014` for `&kp Q`. Everything else in the reply is the Synthetic
    /// Temper's own descriptor, so the form under test is the real form.
    private func reportedBehaviour(
        usage: UInt32,
        schema: Zmk_Behaviors_ConfigSchema? = nil
    ) -> Zmk_Behaviors_CustomBehavior {
        var reported = TemperCustomBehaviourKind.holdTap.reportedBehaviour
        reported.config.append(
            .reported(
                key: "key",
                label: "Key",
                value: .with { $0.hidUsage = usage },
                schema: schema ?? Zmk_Behaviors_ConfigSchema()
            )
        )
        return reported
    }

    private func form(usage: UInt32, schema: Zmk_Behaviors_ConfigSchema? = nil) -> BehaviourForm {
        BehaviourForm(reported: reportedBehaviour(usage: usage, schema: schema))
    }

    // MARK: - Reading the device's spelling

    /// The defect itself: `0x70014` is `Q` — page 0x07, id 0x14 — and it used to
    /// render as `—`, the dash an *unsupported field type* gets.
    func testAPagePrefixedUsageIsNamedAsTheKeyItIs() throws {
        let field = try XCTUnwrap(form(usage: 0x70014)["key"])

        XCTAssertEqual(
            field.value,
            .hidUsage(0x70014),
            "a page-prefixed usage is a usage this client reads, not an unrecognised value"
        )
        XCTAssertNotEqual(field.value, .unrecognised)
        XCTAssertEqual(field.control, .readOnly(.hidUsage))
        XCTAssertEqual(field.displayText(display: .text), "Q", "page 0x07, id 0x14 — HID Usage Tables")
    }

    /// Demo Mode's spelling names the same key: the bare id is not "the old
    /// format" to be migrated, it is how the Synthetic Temper writes a usage.
    func testABareUsageNamesTheSameKeyAsThePagePrefixedOne() throws {
        XCTAssertEqual(try XCTUnwrap(form(usage: 0x14)["key"]).displayText(display: .text), "Q")
        XCTAssertEqual(try XCTUnwrap(form(usage: 0x14)["key"]).value, .hidUsage(0x14))
    }

    /// The consumer page, in both spellings: `0x0C00E9` and `0xE9` are both
    /// Volume Up.
    func testAConsumerUsageIsNamedOnEitherSpelling() throws {
        XCTAssertEqual(try XCTUnwrap(form(usage: 0x0C00E9)["key"]).displayText(display: .text), "VOL+")
        XCTAssertEqual(try XCTUnwrap(form(usage: 0xE9)["key"]).displayText(display: .text), "VOL+")
    }

    /// An unknown page or an unknown id is still a usage, so it is still the hex
    /// of the value the device sent — the exact number, page prefix included —
    /// rather than the dash a value of an unknown *kind* gets.
    func testAnUnnamedUsageShowsTheNumberTheDeviceSent() throws {
        let unknownPage = try XCTUnwrap(form(usage: 0x10009)["key"])
        XCTAssertEqual(unknownPage.value, .hidUsage(0x10009))
        XCTAssertEqual(unknownPage.displayText(display: .text), "0x10009", "the whole value, not a masked guess")
        XCTAssertEqual(unknownPage.control, .readOnly(.hidUsage))

        let unnamedOnTheKeyboardPage = try XCTUnwrap(form(usage: 0x700FF)["key"])
        XCTAssertEqual(unnamedOnTheKeyboardPage.displayText(display: .text), "0x700FF")
        XCTAssertEqual(
            unnamedOnTheKeyboardPage.control,
            .readOnly(.hidUsage),
            "an unnamed usage is not an unrecognised value"
        )
    }

    /// A device that pairs a usage with a schema that cannot bound it gets no
    /// editor: the field is still shown and named, and still not written.
    func testAUsageWithAMismatchedSchemaStillGetsNoEditor() throws {
        let field = try XCTUnwrap(
            form(usage: 0x70014, schema: .integer(min: 0, max: 5000))["key"]
        )
        XCTAssertEqual(field.value, .hidUsage(0x70014), "the number is kept as sent")
        XCTAssertEqual(field.control, .readOnly(.hidUsage))
        XCTAssertFalse(field.isEditable)
        XCTAssertEqual(field.hint, "A HID usage, which the keyboard reports without bounds, so it is shown and not written.")
    }

    // MARK: - The three consequences that were checked

    /// Consequence 1 does not exist in the sub-binding panel: it describes the
    /// *cells* a behaviour takes (`Key`, and the metadata's own maxima), and holds
    /// no value, so there is no usage there to render wrongly. Its labels and its
    /// note are the metadata's, unchanged by this fix.
    func testTheSubBindingPanelDescribesCellsAndHoldsNoValue() {
        let subBindings = BehaviourSubBindings(
            metadata: TemperCustomBehaviourKind.holdTap.parameterMetadata
        )
        XCTAssertEqual(subBindings.cellCount, 2)
        XCTAssertEqual(
            subBindings.cells[0].label,
            "Cell 1 — Key (a HID usage, up to 0xE7 or 0x29C)",
            "the bounds are the ids the metadata reports, not a whole page-prefixed value"
        )
    }

    /// The note that keeps the panel honest is unchanged, word for word.
    func testTheSubBindingsNoteIsUnchanged() {
        XCTAssertEqual(
            BehaviourSubBindings.explanatoryNote,
            "Sub-bindings are fixed by the devicetree node a runtime behaviour wraps, and the "
                + "keymap binding that uses it supplies the values. The keyboard has no request that "
                + "edits them here, so they are shown read-only."
        )
    }

    /// Consequence 2 does not exist here either, and this is the test that would
    /// fail if it started to: the route neither clamps nor writes a usage. A form
    /// edit sends only the fields the user changed, so the usage the keyboard
    /// reported is not in the frame at all — there is no write for a bare clamp to
    /// mangle on the way out.
    func testAUsageFieldIsShownAndNeverWritten() {
        var form = BehaviourForm(reported: reportedBehaviour(usage: 0x70014))
        XCTAssertEqual(form["key"]?.isEditable, false)
        XCTAssertNil(form["key"]?.issue(), "a read-only field never makes the form unwritable")

        form.setInteger("tapping_term_ms", 250)

        XCTAssertEqual(
            form.configFields().map(\.key),
            ["tapping_term_ms"],
            "the usage is not sent back: the device already holds it"
        )
        XCTAssertTrue(form.isValid)
    }

    /// And the one place a usage value could ever be put on the wire carries the
    /// number exactly as the device sent it. `min(0x70014, max(0xE7, 0x29C))` —
    /// the bare clamp the picker used to apply — would make this `0x29C`, a number
    /// that is not a usage on any page, which the firmware refuses.
    func testAUsageTravelsOnTheWireSpelledAsTheDeviceSentIt() {
        func wire(_ usage: UInt32) -> Zmk_Behaviors_ConfigValue.OneOf_V? {
            BehaviourFieldValue.hidUsage(usage).proto.v
        }

        XCTAssertEqual(wire(0x70014), .hidUsage(0x70014))
        XCTAssertEqual(wire(0x0C00E9), .hidUsage(0x0C00E9))
        XCTAssertEqual(wire(0x14), .hidUsage(0x14))
        XCTAssertNotEqual(
            wire(0x70014),
            .hidUsage(0x29C),
            "a bare clamp against the metadata maxima is exactly what must not happen"
        )
    }

    // MARK: - End to end: a keyboard that reports a page-prefixed usage

    /// The same walk the owner's keyboard takes, radio-free: the pool reply
    /// carries a page-prefixed `hid_usage`, the route opens that behaviour's form,
    /// and the form names the key. Saving an unrelated field sends that field
    /// alone, so nothing on the way out can re-spell or clamp the usage.
    func testAPagePrefixedUsageFromTheKeyboardIsNamedInTheOpenForm() async throws {
        let behaviour = reportedBehaviour(usage: 0x70014)
        let recorder = ConfigWriteRecorder()

        let session = SyntheticDeviceSession(persona: .temper)
        let link = InterceptingTransport(wrapping: session.clientTransport) { request in
            if request.isGetCustomBehaviors {
                return StudioReply.behaviors(request.requestID, .with {
                    $0.getCustomBehaviors = .with {
                        $0.max = 12
                        $0.behaviors = [behaviour]
                    }
                })
            }
            if let write = request.setCustomBehavior {
                recorder.record(write.config)
                return StudioReply.behaviors(
                    request.requestID,
                    .with { $0.setCustomBehavior = .setCustomBehaviorRespOk }
                )
            }
            return nil
        }

        let client = StudioClient(transport: link, deadlines: SystemDeadlineScheduler())
        _ = try await client.getDeviceInfo()
        _ = try await client.getLockState()
        _ = try await client.probeCapabilities()

        let model = BehavioursModel(gateway: StudioBehaviourGateway(client: client))
        await model.load()
        model.beginEdit(behaviour.id)

        let editor = try XCTUnwrap(model.editor)
        let field = try XCTUnwrap(editor.form["key"])
        XCTAssertEqual(field.value, .hidUsage(0x70014), "the route's own decode of the reply")
        XCTAssertEqual(field.displayText(display: .text), "Q")
        XCTAssertEqual(field.control, .readOnly(.hidUsage))
        XCTAssertEqual(editor.subBindings.cellCount, 2, "the read-only panel is still shown")
        XCTAssertTrue(model.canSave, "a read-only field does not block the form")

        model.update("tapping_term_ms", to: .integer(260))
        await model.save()

        XCTAssertNil(model.notice)
        XCTAssertEqual(recorder.writes.count, 1, "one batch, carrying the edited field")
        let written = try XCTUnwrap(recorder.writes.first)
        XCTAssertEqual(written.map(\.key), ["tapping_term_ms"])
        XCTAssertEqual(written.first?.value.v, Zmk_Behaviors_ConfigValue.OneOf_V.intValue(260))
        XCTAssertFalse(
            written.contains { if case .hidUsage? = $0.value.v { true } else { false } },
            "the usage the keyboard sent is not written back, so nothing can clamp it"
        )
    }
}

// MARK: - Scripted answers

extension Zmk_Studio_Request {
    /// Whether this request is one `behaviors.get_custom_behaviors`.
    var isGetCustomBehaviors: Bool {
        guard case .behaviors(let behaviors) = subsystem,
              case .getCustomBehaviors? = behaviors.requestType
        else { return false }
        return true
    }

    /// This request's `set_custom_behavior`, when it is one.
    var setCustomBehavior: Zmk_Behaviors_SetCustomBehaviorRequest? {
        guard case .behaviors(let behaviors) = subsystem,
              case .setCustomBehavior(let set)? = behaviors.requestType
        else { return nil }
        return set
    }
}

/// The config fields of every `set_custom_behavior` the route sent, so a test can
/// assert on the frame rather than on the model's belief about it.
final class ConfigWriteRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [[Zmk_Behaviors_ConfigField]] = []

    func record(_ fields: [Zmk_Behaviors_ConfigField]) {
        lock.withLock { recorded.append(fields) }
    }

    var writes: [[Zmk_Behaviors_ConfigField]] {
        lock.withLock { recorded }
    }
}
