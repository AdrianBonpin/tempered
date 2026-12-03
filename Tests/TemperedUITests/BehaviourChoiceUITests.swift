import XCTest

/// A behaviour's **fixed choices**, joined up in Demo Mode: the grid of squares a long set
/// opens, the write a pick makes, ⌘Z writing the prior binding back, and the second cell a
/// command brings with it.
///
/// This is the flow `CriticalFlows` lists, and it is the one surface the choice grid landed
/// without: until now the sheet was pinned by unit tests (`BehaviourChoiceTests`,
/// `BehaviourAlternativesTests`) and no running app ever opened it, because the Synthetic
/// Temper described no enumeration at all. The device now reports `&bt` as the firmware does —
/// two alternative sets, six commands, the values named — so the grid is reachable in Demo
/// Mode and can be driven like a person drives it.
///
/// What only a running app can prove, in order:
///
/// - a key holding `&bt BT_SEL 1` reads as **that command with its profile number**, both
///   cells on screen, instead of the old "not one of the options this keyboard reports";
/// - a key holding `&bt BT_CLR` has one cell, and its command is named by the keyboard;
/// - the control opens a sheet of six squares — every command of **both** alternatives,
///   Select Profile and Disconnect Profile included — and every pick is the parameter write
///   the picker already had, so ⌘Z puts the old binding back;
/// - picking Select Profile **reveals the profile argument**, and the session writes both
///   cells.
///
/// Demo Mode only (AGENTS.md: UI tests target the Synthetic Device, never hardware), and one
/// method, because it is one flow.
///
/// Requires a GUI login session (Aqua); there is no headless substitute for XCUITest on macOS.
final class BehaviourChoiceUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// A static text's string on macOS: SwiftUI publishes a `Text`'s string as the element's
    /// accessibility *value*, not its label.
    private func string(_ element: XCUIElement) -> String {
        (element.value as? String) ?? element.label
    }

    private func attachScreenshot(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Launches Demo Mode on the Temper and opens the **CTL** layer, which is the layer whose
    /// keys carry `&bt` (`config/temper.keymap`: key 6 is `&bt BT_CLR`, keys 7–9 are
    /// `&bt BT_SEL 0/1/2`).
    @MainActor
    private func openTheBluetoothKeys() -> XCUIApplication {
        let app = XCUIApplication.demo("temper")

        XCTAssertTrue(
            waitUntilExists(app.buttons["keymap.key.0"], timeout: 30),
            "the Keymap route should draw the keyboard's keys once the session is live"
        )
        XCTAssertTrue(app.staticTexts["demo.banner"].exists, "Demo Mode always shows its banner")

        app.buttons["keymap.layer.1"].click()
        XCTAssertTrue(
            waitUntilExists(app.descendants(matching: .any)["keymap.canvas.layer.1"], timeout: 10),
            "CTL is the layer that carries the Bluetooth keys"
        )
        XCTAssertTrue(waitUntilValue(app.staticTexts["keymap.active-layer"], is: "CTL"))
        return app
    }

    /// The sentence the picker reads back for the selected key — `BindingPhrase`, derived from
    /// the metadata and the binding the keyboard now holds. It is the assertion that proves a
    /// write landed: it names the command and its profile.
    @MainActor
    private func phrase(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts["picker.phrase"]
    }

    // MARK: - The flow

    @MainActor
    func testTheChoiceGridPicksWritesUndoesAndRevealsTheProfileArgument() throws {
        let app = openTheBluetoothKeys()

        // A key that already holds `BT_SEL 1`: the binding is read in the shape its second
        // alternative declares — the command *and* its profile — which is the bug this flow
        // exists for. Before the alternatives were modelled this key read "not one of the
        // options this keyboard reports", with no way to edit the number.
        app.buttons["keymap.key.8"].click()
        XCTAssertTrue(waitUntilExists(app.staticTexts["picker.title"], timeout: 10))

        let command = app.buttons["picker.parameter.0"]
        XCTAssertTrue(waitUntilExists(command, timeout: 10), "`&bt`'s command has a control")
        XCTAssertEqual(string(command), "Select Profile", "the keyboard's own name for the value")

        XCTAssertTrue(
            waitUntilExists(app.descendants(matching: .any)["picker.parameter.1"], timeout: 10),
            "a command that takes a profile has a second cell, so the profile is editable"
        )
        XCTAssertTrue(
            waitUntilValue(phrase(app), is: "Bluetooth: Command = Select Profile, Profile = 1"),
            "the binding reads as its command and its profile number: got \(string(phrase(app)))"
        )

        // Now a key whose command takes no profile at all: one cell, and the keyboard's own
        // word for it. The same behaviour, the other alternative.
        app.buttons["keymap.key.6"].click()
        XCTAssertTrue(waitUntilExists(app.staticTexts["picker.title"], timeout: 10))
        XCTAssertTrue(waitUntilValue(phrase(app), is: "Bluetooth: Command = Clear Selected Profile"))
        XCTAssertTrue(waitUntilExists(command, timeout: 10))
        XCTAssertEqual(string(command), "Clear Selected Profile")
        XCTAssertFalse(
            app.descendants(matching: .any)["picker.parameter.1"].exists,
            "a no-argument command has no profile cell — it is not a cell with an empty value"
        )
        attachScreenshot("behaviour-choice-one-cell", app)

        // The control opens the sheet: six squares, because the two alternatives are read
        // together. Select Profile and Disconnect Profile are the two a client that read only
        // the first set could not offer at all.
        command.click()

        let sheetTitle = app.staticTexts["picker.parameter.0.sheet.title"]
        XCTAssertTrue(waitUntilExists(sheetTitle, timeout: 10), "the control opens the choice sheet")
        XCTAssertTrue(
            waitUntilValue(app.staticTexts["picker.parameter.0.sheet.current"], is: "Clear Selected Profile"),
            "the sheet says what the parameter holds"
        )
        XCTAssertEqual(string(app.staticTexts["picker.parameter.0.sheet.count"]), "6 options")

        let selectProfile = app.buttons["picker.parameter.0.option.3"]
        let disconnectProfile = app.buttons["picker.parameter.0.option.5"]
        XCTAssertTrue(waitUntilExists(selectProfile, timeout: 10), "Select Profile is offerable")
        XCTAssertEqual(selectProfile.label, "Select Profile, option 3", "named by the keyboard, numbered by the wire")
        XCTAssertTrue(disconnectProfile.exists, "Disconnect Profile is offerable too")
        XCTAssertEqual(disconnectProfile.label, "Disconnect Profile, option 5")

        // The line under the grid is the device's name plus this app's explanation of what the
        // command does — never a guessed one, and never "only by its number" for a keyboard
        // that sent names.
        selectProfile.hover()
        XCTAssertTrue(
            waitUntilValue(
                app.staticTexts["picker.parameter.0.sheet.detail"],
                is: "Select Profile · Bluetooth — select which Bluetooth profile is active"
            ),
            "the square under the pointer is the one the line describes: got \(string(app.staticTexts["picker.parameter.0.sheet.detail"]))"
        )
        attachScreenshot("behaviour-choice-grid", app)

        // The pick: one write through the picker's own parameter path, and the profile cell the
        // chosen command brings appears with it.
        selectProfile.click()

        XCTAssertTrue(
            waitUntilGone(sheetTitle, timeout: 10),
            "a pick closes the sheet and writes — closing it without a pick would write nothing"
        )
        XCTAssertTrue(
            waitUntilValue(phrase(app), is: "Bluetooth: Command = Select Profile, Profile = 0"),
            "the write carries both cells: the command, and the profile it brought at zero: got \(string(phrase(app)))"
        )
        XCTAssertTrue(
            waitUntilExists(app.descendants(matching: .any)["picker.parameter.1"], timeout: 10),
            "choosing Select Profile reveals the profile argument"
        )
        XCTAssertEqual(string(command), "Select Profile")
        attachScreenshot("behaviour-choice-profile-revealed", app)

        // ⌘Z writes the prior binding back — the command that takes no profile, with its cell
        // gone again, because the shape follows what the keyboard holds.
        app.buttons["keymap.key.6"].click()
        XCTAssertTrue(waitUntilValue(phrase(app), is: "Bluetooth: Command = Select Profile, Profile = 0"))
        app.typeKey("z", modifierFlags: .command)

        XCTAssertTrue(
            waitUntilValue(phrase(app), is: "Bluetooth: Command = Clear Selected Profile"),
            "⌘Z put the binding the key held before the pick back on the keyboard: got \(string(phrase(app)))"
        )
        XCTAssertTrue(
            waitUntilGone(app.descendants(matching: .any)["picker.parameter.1"], timeout: 10),
            "and the profile cell went with the command that took it"
        )
        XCTAssertEqual(
            string(app.buttons["picker.parameter.0"]),
            "Clear Selected Profile",
            "the control follows the shape, not the other way round"
        )
        attachScreenshot("behaviour-choice-undone", app)
    }
}
