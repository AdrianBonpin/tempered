import XCTest
@testable import Tempered

/// A behaviour's **alternative** parameter sets: which shape a binding belongs to, what each
/// cell offers, and which name each surface reads.
///
/// `GetBehaviorDetailsResponse.metadata` is `repeated BehaviorBindingParametersSet`, and ZMK
/// accepts a binding when **any** set admits it (`zmk_behavior_check_params_match_metadata`).
/// Reading only the first — which this client did — discarded whole features: `&bt`'s Select
/// Profile and Disconnect Profile could not be chosen, the profile argument never rendered,
/// and a binding already holding `BT_SEL n` was reported as "not one of the options this
/// keyboard reports".
///
/// One rule settles which shape is on screen, so the tests here are about that rule and about
/// the two things that ride on it: nothing the keyboard reported may be unofferable, and a
/// value no set admits must be described as such rather than rewritten.
final class BehaviourAlternativesTests: XCTestCase {
    private let layerIDs: [UInt32] = [0, 1, 2, 3]

    /// `&bt`, from the shared fixture: set 0 is the four no-argument commands, set 1 is the
    /// two that take a profile plus the profile index.
    private var bluetooth: BehaviourMetadata { BehaviourMetadataFixtures.bluetooth }

    // MARK: - The rule

    /// A binding the second alternative admits is drawn as the second alternative — both
    /// cells, profile included. This is the bug's whole shape: `BT_SEL 1` is param1 = 3,
    /// param2 = 1, and set 0 does not admit param1 = 3.
    func testAHeldBindingTakesTheAlternativeThatAdmitsIt() {
        let selectProfile = bluetooth.shape(matching: [3, 1])
        XCTAssertEqual(selectProfile.count, 2, "Select Profile takes a profile, so both cells are drawn")
        XCTAssertEqual(selectProfile.map(\.name), ["", "Profile"], "the profile cell is the device's own word")

        let disconnect = bluetooth.shape(matching: [5, 0])
        XCTAssertEqual(disconnect.count, 2, "Disconnect Profile takes one too — including profile zero")

        let clear = bluetooth.shape(matching: [0, 0])
        XCTAssertEqual(clear.count, 1, "a no-argument command has one cell, not two")
    }

    /// With nothing held, the shape is the first set that admits a value — the set a fresh
    /// assign is pre-filled from. For `&bt` that is the no-argument command set, so a new
    /// `&bt` is `Clear Selected Profile` and not "whichever set happens to sort first".
    func testAnUnheldBindingTakesTheFirstSetThatAdmitsAValue() {
        XCTAssertEqual(bluetooth.defaultShape.count, 1)
        XCTAssertEqual(bluetooth.defaultShape, bluetooth.shape(matching: [0, 0]))

        let draft = BehaviourDraft(metadata: bluetooth, layerIDs: layerIDs)
        XCTAssertEqual(draft.binding, BindingValue(behaviorID: 10, param1: 0, param2: 0))
        XCTAssertEqual(draft.visibleParameters.count, 1, "no profile until a command takes one")
    }

    /// A value **no** alternative admits: the default shape is drawn so the parameter is still
    /// editable, and the cell's own value is left exactly as the device sent it. Rewriting it
    /// to fit would hide the one thing worth saying — that this keyboard holds a value it does
    /// not describe.
    func testAValueNoSetAdmitsIsKeptAndDrawnAsTheDefaultShape() {
        XCTAssertEqual(bluetooth.shape(matching: [7, 0]), bluetooth.defaultShape)

        let draft = BehaviourDraft(
            metadata: bluetooth,
            layerIDs: layerIDs,
            prefill: BindingValue(behaviorID: 10, param1: 7, param2: 0)
        )
        XCTAssertEqual(draft.parameters, [7, 0], "a held value is never rewritten to fit a shape")
        XCTAssertEqual(
            draft.editors.count, 1,
            "and it is drawn as the shape that at least can edit it"
        )
    }

    /// The firmware's own matching rules, pinned at the level the client must agree with:
    /// a cell the set declares nothing for admits **only zero**, constants are exact, a range
    /// includes its ends, and a layer cell admits what it is given (its bound is the keymap's).
    func testASetAdmitsWhatTheFirmwareWouldAccept() {
        // The wire's shape: two cells declared, the second with no description at all — so it
        // admits 0 and nothing else, which is the firmware's own rule for a set that lists no
        // values for a cell.
        let noArgument = BehaviourParameterSet(parameters: [
            BehaviourParameter(name: "", domains: [.constant(0), .constant(1)]),
            BehaviourParameter(name: "", domains: []),
        ])
        XCTAssertTrue(noArgument.admits([0, 0]))
        XCTAssertTrue(noArgument.admits([1, 0]))
        XCTAssertFalse(noArgument.admits([2, 0]), "2 is not one of the constants")
        XCTAssertFalse(noArgument.admits([0, 3]), "a cell the set declares nothing for must be zero")
        XCTAssertEqual(noArgument.shape.count, 1, "and a control draws the one cell it has")

        let profile = BehaviourParameterSet(parameters: [
            BehaviourParameter(name: "", domains: [.constant(3)]),
            BehaviourParameter(name: "Profile", domains: [.range(minimum: 0, maximum: 5)]),
        ])
        XCTAssertTrue(profile.admits([3, 0]), "the range includes its lower bound")
        XCTAssertTrue(profile.admits([3, 5]), "and its upper bound")
        XCTAssertFalse(profile.admits([3, 6]), "a profile past the device's bound is not this shape")
        XCTAssertTrue(profile.admits([3]), "a cell the binding does not carry reads as zero, which the range admits")
        XCTAssertFalse(profile.admits([4, 1]), "only the two commands that take a profile are in this set")

        let twoCells = BehaviourParameterSet(parameters: [
            BehaviourParameter(name: "Layer", domains: [.layerID]),
            BehaviourParameter(name: "Key", domains: [.hidUsage(keyboardMax: 0xE7, consumerMax: 0x29C)]),
        ])
        XCTAssertTrue(twoCells.admits([6, 0x2C]))
        XCTAssertTrue(twoCells.admits([99, 0x2C]), "a layer's bound is the keymap's, not the metadata's")
        XCTAssertFalse(twoCells.admits([6, 0]), "a usage of zero is not a key")
    }

    // MARK: - Nothing may be lost

    /// The completeness rule, against the **device's** metadata rather than against this
    /// app's notes: every command the keyboard reports in either alternative is offerable, and
    /// the profile cell is offerable the moment a command that takes one is chosen.
    func testEveryCommandTheKeyboardReportsInEitherSetIsOfferable() throws {
        let reported = bluetooth.parameterSets.flatMap { set in
            set.parameters.first?.admittedDomains.compactMap(\.constantValue) ?? []
        }
        XCTAssertEqual(Set(reported), [0, 1, 2, 3, 4, 5], "the fixture reports both alternatives")

        let choice = try XCTUnwrap(
            BehaviourParameterEditor(bluetooth.admittedParameter(cell: 0, matching: [0, 0]))
                .choice(behaviourName: bluetooth.displayName, parameterName: "Command")
        )
        XCTAssertEqual(
            choice.options.map(\.value), reported.sorted(),
            "every command of every alternative, in the device's own order"
        )
        XCTAssertTrue(choice.options.contains { $0.value == 3 }, "Select Profile is offerable")
        XCTAssertTrue(choice.options.contains { $0.value == 5 }, "Disconnect Profile is offerable")
        XCTAssertEqual(choice.layout, .grid, "six commands is past the menu's threshold")
    }

    /// Choosing Select Profile reveals the profile argument, and the write carries **both**
    /// cells — which is the flow a person performs in the picker.
    func testChoosingSelectProfileRevealsTheProfileAndTheWriteCarriesBoth() {
        var draft = BehaviourDraft(
            metadata: bluetooth,
            layerIDs: layerIDs,
            prefill: BindingValue(behaviorID: 10, param1: 0, param2: 0)
        )
        XCTAssertEqual(draft.visibleParameters.count, 1)

        draft.setParameter(at: 0, to: 3)
        XCTAssertEqual(draft.visibleParameters.map(\.index), [0, 1], "the profile cell appears")
        XCTAssertEqual(draft.visibleParameters[1].editor, .range(minimum: 0, maximum: 5))
        XCTAssertEqual(draft.parameterName(at: 1), "Profile")

        draft.setParameter(at: 1, to: 2)
        XCTAssertEqual(
            draft.binding,
            BindingValue(behaviorID: 10, param1: 3, param2: 2),
            "one write, carrying the command and its profile"
        )
    }

    /// The reverse direction: a command that takes no profile drops the profile with the
    /// shape, so the binding written is one the keyboard accepts. `&bt BT_CLR 2` is not a
    /// binding any set admits — and the firmware would refuse it.
    func testChoosingACommandWithNoProfileDropsTheProfileItHeld() {
        var draft = BehaviourDraft(
            metadata: bluetooth,
            layerIDs: layerIDs,
            prefill: BindingValue(behaviorID: 10, param1: 3, param2: 2)
        )
        XCTAssertEqual(draft.parameters, [3, 2])

        draft.setParameter(at: 0, to: 1)
        XCTAssertEqual(draft.parameters, [1, 0], "the profile went with the shape that had one")
        XCTAssertEqual(draft.binding, BindingValue(behaviorID: 10, param1: 1, param2: 0))
        XCTAssertTrue(
            bluetooth.parameterSets.contains { $0.admits([draft.binding.param1, draft.binding.param2]) },
            "and the keyboard's own validation accepts what would be written"
        )
    }

    /// A behaviour with no alternatives is untouched by any of this: one set, its own
    /// shape, its own names.
    func testASingleSetIsUnaffected() {
        let keyTap = BehaviourMetadataFixtures.metadata(
            id: 6,
            name: "Layer Tap",
            param1: [BehaviourMetadataFixtures.layer()],
            param2: [BehaviourMetadataFixtures.usage()]
        )
        XCTAssertEqual(keyTap.parameterSets.count, 1)
        XCTAssertEqual(keyTap.defaultShape.map(\.name), ["Layer", "Key"])
        XCTAssertEqual(keyTap.shape(matching: [2, 0x2C]).map(\.name), ["Layer", "Key"])

        let draft = BehaviourDraft(
            metadata: keyTap,
            layerIDs: layerIDs,
            prefill: BindingValue(behaviorID: 6, param1: 2, param2: 0x2C)
        )
        XCTAssertEqual(draft.binding, BindingValue(behaviorID: 6, param1: 2, param2: 0x2C))
        XCTAssertEqual(draft.parameterName(at: 0), "Layer")
        XCTAssertEqual(draft.parameterName(at: 1), "Key")
    }

    // MARK: - The names, from the device

    /// The firmware writes each value's `display_name` into the description's `name`, and the
    /// value type says which kind of name it is: a `constant`'s names the **value**, anything
    /// else's names the **cell**. Reading the first non-empty one as the cell's is what
    /// labelled a `&bt` parameter row "Next Profile".
    func testAValuesNameIsNotTheCellsName() {
        let cell = bluetooth.admittedParameter(cell: 0, matching: [0, 0])
        XCTAssertEqual(cell.name, "", "every name in this cell belongs to a value")
        XCTAssertEqual(cell.valueName(1), "Next Profile")
        XCTAssertEqual(cell.valueName(5), "Disconnect Profile", "from the other alternative")

        let profile = bluetooth.admittedParameter(cell: 1, matching: [3, 0])
        XCTAssertEqual(profile.name, "Profile", "a range's name is the cell's, not a value's")
        XCTAssertNil(profile.valueName(0), "a range names no value")
    }

    /// The cell's header names the cell: the keyboard's word, this app's word for a command
    /// set it knows, or a word derived from the shape — never one of the values.
    func testAParameterCellIsNamedForWhatItIs() {
        var draft = BehaviourDraft(
            metadata: bluetooth,
            layerIDs: layerIDs,
            prefill: BindingValue(behaviorID: 10, param1: 0, param2: 0)
        )
        XCTAssertEqual(draft.parameterName(at: 0), "Command", "not \"Clear Selected Profile\"")
        XCTAssertNotEqual(draft.parameterName(at: 0), draft.shape[0].valueName(0))

        draft.setParameter(at: 0, to: 3)
        XCTAssertEqual(draft.parameterName(at: 0), "Command")
        XCTAssertEqual(draft.parameterName(at: 1), "Profile", "the device's own word for that cell")

        // A behaviour this app cannot name, whose cell declares values and nothing else: the
        // word comes from the shape, which is still a fact about the cell.
        let widget = BehaviourMetadataFixtures.metadata(
            id: 4095,
            name: "Synthetic Widget",
            param1: [BehaviourMetadataFixtures.constant(1), BehaviourMetadataFixtures.constant(2)]
        )
        let widgetDraft = BehaviourDraft(metadata: widget, layerIDs: layerIDs)
        XCTAssertEqual(widgetDraft.parameterName(at: 0), "Choice")
    }

    /// The per-value names are carried through to the option the square draws, and the
    /// "only by its number" sentence is said **only** when the device really sent no name.
    func testTheDevicesNamesArePreferredAndTheNumberSentenceIsConditional() throws {
        let namedChoice = try XCTUnwrap(
            BehaviourParameterEditor(bluetooth.admittedParameter(cell: 0, matching: [0, 0]))
                .choice(behaviourName: "Bluetooth", parameterName: "Command")
        )
        let named = try XCTUnwrap(namedChoice.option(for: 1))
        XCTAssertEqual(named.deviceName, "Next Profile")
        XCTAssertEqual(named.short, "Next Profile", "the device's name is the label")
        XCTAssertEqual(named.authored?.label, "Next", "the authored word survives as the fallback")
        XCTAssertFalse(
            named.explanation.contains("only by its number"),
            "a keyboard that named its commands must not be reported as having sent numbers"
        )

        let unnamedChoice = try XCTUnwrap(
            BehaviourParameterEditor(
                BehaviourMetadataFixtures.metadata(
                    id: 3,
                    name: "Synthetic Widget",
                    param1: [BehaviourMetadataFixtures.constant(1)]
                ).parameters[0]
            )
            .choice(behaviourName: "Synthetic Widget", parameterName: "Mode")
        )
        let unnamed = try XCTUnwrap(unnamedChoice.option(for: 1))
        XCTAssertNil(unnamed.deviceName)
        XCTAssertEqual(unnamed.short, "1")
        XCTAssertEqual(
            unnamed.explanation,
            "1 · Synthetic Widget · the keyboard names this option only by its number"
        )
    }
}
