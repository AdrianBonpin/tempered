import XCTest

/// Critical flow 5 of ticket 23: **the export/import round trip**, from the rail's own
/// two buttons, over a live Demo Mode session.
///
/// ## What this covers, and the one thing it does not
///
/// Export and Import sit behind native panels, and an `NSSavePanel` cannot be driven
/// from XCUITest: since macOS 10.15 the panel's UI is drawn by an out-of-process
/// service, so its Save button is not a click this process can make, and opening one
/// anyway would leave it on screen — holding the machine-wide test lock — until a
/// person answered it. That is why the two honest options were a test-only seam or
/// proving the round trip below the panel, and this file takes the seam:
/// `--ui-test-document-directory <path>` (`KeymapArchiveFiles`) replaces *the panel*
/// with a directory and changes nothing else. So everything above the panel runs for
/// real here — the rail's buttons, `DocumentRailModel`, `KeymapArchiveTransfer`'s read,
/// validate and apply against the Synthetic Temper, and the report in the rail — and
/// the panel itself (`ArchiveFilePanels`, twenty lines of AppKit) is the one part that
/// is not E2E-covered. `KeymapArchiveImportTests` already pins the round trip below the
/// panel, so a copy of it here would have bought nothing; this is the coverage that did
/// not exist.
///
/// The seam is inert without both arguments (`UITestLaunchTests`), which is what keeps
/// a real session's Export going to a save panel.
///
/// ## The flow, in the order a person would do it
///
/// 1. Edit a key, so the document is not the keyboard's stock state.
/// 2. Export it, and read the rail's report: the file it wrote, named after the keyboard.
/// 3. Change the keyboard back, so it now disagrees with the document.
/// 4. Import. The rail's report is `KeymapArchiveOutcome`'s own sentence — one item
///    written — and the keycap the edit changed comes back, which is the round trip.
/// 5. Export again and import *that*: the keyboard already matches, so nothing is
///    written. That closes the loop: the document an import produces re-exports to a
///    document the keyboard already holds.
///
/// Requires a GUI login session (Aqua); there is no headless substitute for XCUITest on
/// macOS.
final class DocumentRoundTripUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// The rail's report headline — `rail.report.headline` — and a static text's string
    /// on macOS, which SwiftUI publishes through `value`.
    @MainActor
    func testExportThenImportRoundTripsThroughTheRailsOwnButtons() throws {
        // A directory per run, named here rather than created here: the app makes it
        // when Export writes, and nothing in a test bundle may touch the filesystem
        // (`scripts/lint.sh` — the unit host is app-hosted, so its file reads trip the
        // Documents-folder TCC prompt).
        let directory = NSTemporaryDirectory() + "tempered-uitest-documents-" + UUID().uuidString
        let app = XCUIApplication.demo("temper", documentDirectory: directory)

        let keyZero = app.buttons["keymap.key.0"]
        XCTAssertTrue(
            waitUntilExists(keyZero, timeout: 30),
            "the Keymap route should draw the keyboard's keys once the session is live"
        )

        // The rail starts collapsed (the canvas gets the page), and its two verbs are what this
        // flow is about: one toolbar click brings it back.
        XCTAssertTrue(openDocumentRail(in: app), "the Document Rail opens behind its toolbar toggle")

        // 1. One edit, made the way a person makes one (the same click sequence
        // `QuickAssignUITests` and `UnsavedChangesUITests` use, for the same reason:
        // the picker is a lazy list, so the search comes before the click).
        keyZero.click()
        XCTAssertTrue(waitUntilExists(app.staticTexts["picker.title"], timeout: 10), "selecting a key opens the picker")
        let search = app.textFields["picker.search"]
        search.click()
        search.typeText("momentary")
        XCTAssertTrue(waitUntilExists(app.buttons["picker.behaviour.3"], timeout: 10))
        app.buttons["picker.behaviour.3"].click()
        XCTAssertTrue(
            // The value carries the binding **and** ticket 07's layer-key mark, because
            // a &mo is a layer key from the moment it is written.
            waitUntilValue(keyZero, is: "KEY, ML, Momentary Layer, holds KEY open while held"),
            "the edit has to land before there is anything worth exporting"
        )

        // 2. Export. The report is `DocumentRailReport.exported`'s sentence, and the file
        // name in it is the one the save panel would have suggested for this keyboard.
        let report = app.staticTexts["rail.report.headline"]
        let exported = "Exported this keyboard's editable state to RanTemper-keymap.json."

        app.buttons["rail.export"].click()
        XCTAssertTrue(
            waitUntilValue(report, is: exported, timeout: 30),
            "Export should write the document and say which file it wrote: got \(String(describing: report.value))"
        )

        // 3. Disagreement. ⌘Z writes the prior binding back over the edit, so the keyboard
        // is now in a state the exported document does not describe — and the click on
        // the keycap first is what makes ⌘Z the editor's undo rather than the search
        // field's (the same order `QuickAssignUITests` relies on).
        keyZero.click()
        XCTAssertTrue(waitUntilExists(app.staticTexts["picker.title"], timeout: 10))
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(
            waitUntilValue(keyZero, is: "Q, KP, Key Press"),
            "the keyboard has to differ from the document before the import proves anything"
        )

        // 4. Import: validate the document whole against the keyboard, then write only
        // what differs — one binding. The rail says so in the outcome's own words, and
        // the keycap the edit changed comes back.
        app.buttons["rail.import"].click()
        XCTAssertTrue(
            waitUntilValue(report, beginsWith: "The document was applied: 1 item written", timeout: 60),
            "Import should apply exactly the one binding that differed, in the outcome's own sentence: got \(String(describing: report.value))"
        )
        XCTAssertTrue(
            waitUntilValue(keyZero, is: "KEY, ML, Momentary Layer, holds KEY open while held"),
            "the round trip put the exported binding back on the keyboard"
        )

        // 5. The loop closes: export the state the import produced, import it again, and
        // the keyboard already holds every item of it. This is the assertion that the
        // document is the keyboard's own answers and not an approximation of them.
        app.buttons["rail.export"].click()
        XCTAssertTrue(
            waitUntilValue(report, is: exported, timeout: 30),
            "the re-export should write the same document name again: got \(String(describing: report.value))"
        )

        app.buttons["rail.import"].click()
        XCTAssertTrue(
            waitUntilValue(
                report,
                is: "The keyboard already matched the document: nothing needed writing.",
                timeout: 60
            ),
            "importing the document the keyboard just produced must write nothing: got \(String(describing: report.value))"
        )
    }
}
