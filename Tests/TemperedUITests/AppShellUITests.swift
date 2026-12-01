import XCTest

/// The shell's critical paths, on Demo Mode — the only full editor a test can
/// drive without hardware (AGENTS.md: UI tests target Demo Mode, never a real
/// keyboard).
///
/// Ticket 08 owns five of them: the connect screen exists on first launch, Demo
/// Mode opens the shell under its banner, the lock modal is non-dismissable and
/// the synthetic gesture reopens editing, the stock persona visibly disables the
/// fork-only routes, and the menu bar carries the app-standard items.
///
/// Requires a GUI login session (Aqua); there is no headless substitute for
/// XCUITest on macOS.
final class AppShellUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// A static text's string on macOS: SwiftUI publishes a `Text`'s string as the
    /// element's accessibility *value*, not its label (a `Label` publishes both).
    /// Reading one and not the other is how a shell test passes while asserting
    /// nothing.
    private func string(_ element: XCUIElement) -> String {
        (element.value as? String) ?? element.label
    }

    /// Waits for the serial section to stop being undecided: either it lists a
    /// port, or it says none were found. Written this way so the assertion does not
    /// depend on whether a USB cable happens to be plugged into the machine running
    /// the test — the state machine is what is under test, not the hardware.
    private func waitForSerialListing(in app: XCUIApplication, timeout: TimeInterval = 30) -> Bool {
        let portRows = app.staticTexts.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "connect.transport.usb.port.")
        )
        let empty = app.staticTexts["connect.transport.usb.empty"]
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if portRows.count > 0 || empty.exists { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    // MARK: - Criterion 1: first run is the connect screen

    @MainActor
    func testFirstLaunchShowsTheConnectScreenWithDemoModeAndTransportSections() throws {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "Tempered should open a native window")
        XCTAssertTrue(app.staticTexts["app.title"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["app.tagline"].exists)
        XCTAssertTrue(app.staticTexts["app.version"].exists)

        // Demo Mode is offered immediately.
        let startDemo = app.buttons["connect.demo.start"]
        XCTAssertTrue(startDemo.waitForExistence(timeout: 10), "the connect screen should offer Demo Mode")
        XCTAssertTrue(startDemo.isEnabled)

        // Bluetooth LE is live since ticket 17, and honest about not having
        // scanned yet: a first run shows a button, not a permission prompt and
        // not a list of devices it never looked for.
        let bleStatus = app.staticTexts["connect.transport.ble.status"]
        XCTAssertTrue(bleStatus.waitForExistence(timeout: 10), "the BLE transport section should be present")
        XCTAssertEqual(string(bleStatus), "Not scanning")
        let scan = app.buttons["connect.transport.ble.scan"]
        XCTAssertTrue(scan.exists, "the BLE section must offer a scan")
        XCTAssertTrue(scan.isEnabled, "scanning needs no permission until the button is pressed")
        XCTAssertTrue(
            string(app.staticTexts["connect.transport.ble.copy"]).contains("ZMK Studio service"),
            "the section must say the scan is filtered on the Studio service"
        )
        XCTAssertEqual(
            string(app.staticTexts["connect.transport.ble.empty"]),
            "No keyboards listed yet. Press Scan; the keyboard must be switched on and paired with this Mac.",
            "with no scan run, the section says so instead of pretending to have found nothing"
        )

        // USB serial is live since ticket 19: it looks for a cable the moment the
        // screen appears (no permission to ask for), says what it lists, and then
        // reports an answer — either a port, or that there is none.
        let usbStatus = app.staticTexts["connect.transport.usb.status"]
        XCTAssertTrue(usbStatus.exists, "the USB serial transport section should be present")
        XCTAssertTrue(
            string(app.staticTexts["connect.transport.usb.copy"]).contains("CDC-ACM"),
            "the section must say what it lists"
        )
        let refresh = app.buttons["connect.transport.usb.refresh"]
        XCTAssertTrue(refresh.exists, "the serial section must offer a Refresh")
        XCTAssertTrue(refresh.isEnabled, "listing serial ports needs no permission")
        XCTAssertTrue(
            waitForSerialListing(in: app),
            "the serial section must reach an answer — a port, or that there is none — rather than sit on a placeholder"
        )
        let serialPortRows = app.staticTexts.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "connect.transport.usb.port.")
        )
        if serialPortRows.count == 0 {
            XCTAssertEqual(
                string(app.staticTexts["connect.transport.usb.empty"]),
                "No serial devices found. Plug the keyboard in with a USB data cable; macOS names the port after the keyboard.",
                "with no cable attached, the section says so instead of pretending"
            )
        }

        // Nothing is connected, so there is no shell and no banner yet.
        XCTAssertFalse(app.staticTexts["demo.banner"].exists)
        XCTAssertFalse(app.staticTexts["route.keymap.title"].exists)
    }

    // MARK: - Criteria 2 and 4: Demo Mode runs the shell under a banner

    @MainActor
    func testEnteringDemoModeShowsTheBannerAndAllThreeRoutes() throws {
        let app = XCUIApplication()
        app.launch()

        let startDemo = app.buttons["connect.demo.start"]
        XCTAssertTrue(startDemo.waitForExistence(timeout: 30))
        startDemo.click()

        // The demo banner is the hard requirement: a synthetic device is never
        // mistakable for the user's keyboard.
        let banner = app.staticTexts["demo.banner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 30), "entering Demo Mode must show the demo banner")
        XCTAssertEqual(string(banner), "Demo Mode")

        let bannerDetail = app.staticTexts["demo.banner.detail"]
        XCTAssertTrue(bannerDetail.exists)
        XCTAssertTrue(
            string(bannerDetail).contains("not your keyboard"),
            "the banner must say the device is synthetic: got \(string(bannerDetail))"
        )

        // The shell, with the Temper persona's three routes all open.
        let keymap = app.staticTexts["route.keymap.title"]
        XCTAssertTrue(keymap.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["route.combos.title"].exists)
        XCTAssertTrue(app.staticTexts["route.behaviours.title"].exists)
        XCTAssertFalse(app.staticTexts["route.combos.unavailable"].exists, "the Temper opens the Combos route")
        XCTAssertFalse(app.staticTexts["route.behaviours.unavailable"].exists)
        XCTAssertFalse(app.staticTexts["sidebar.routes.reason"].exists, "nothing is closed on the fork")
        for route in ["keymap", "combos", "behaviours"] {
            XCTAssertTrue(
                app.staticTexts["route.\(route).title"].isEnabled,
                "\(route) should be selectable on the Temper"
            )
        }

        // The session facts come from the device, not from the UI.
        XCTAssertEqual(string(app.staticTexts["sidebar.device-name"]), "RanTemper")
        XCTAssertEqual(string(app.staticTexts["shell.lock.state"]), "Unlocked")
    }

    @MainActor
    func testLeavingDemoModeReturnsToTheConnectScreen() throws {
        let app = XCUIApplication()
        app.launch()

        let startDemo = app.buttons["connect.demo.start"]
        XCTAssertTrue(startDemo.waitForExistence(timeout: 30))
        startDemo.click()
        XCTAssertTrue(app.staticTexts["demo.banner"].waitForExistence(timeout: 30))

        app.buttons["demo.leave"].click()

        XCTAssertTrue(app.buttons["connect.demo.start"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["demo.banner"].exists, "the banner belongs to the session, not to the app")
    }

    // MARK: - Criterion 3: the unlock modal is non-dismissable

    @MainActor
    func testLockedDemoExplainsStudioUnlockAndTheSyntheticGestureReopensEditing() throws {
        let app = XCUIApplication()
        app.launch()

        let lockedPersona = app.buttons["connect.persona.locked-temper"]
        XCTAssertTrue(lockedPersona.waitForExistence(timeout: 30))
        lockedPersona.click()
        app.buttons["connect.demo.start"].click()

        let title = app.staticTexts["lock.modal.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 30), "a locked session must open the unlock modal")

        let explanation = app.staticTexts["lock.modal.explanation"]
        XCTAssertTrue(explanation.exists)
        XCTAssertTrue(
            string(explanation).lowercased().contains("studio_unlock"),
            "the modal must explain the studio_unlock key in plain language"
        )

        // Non-dismissable: Esc must not close it.
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        XCTAssertTrue(title.waitForExistence(timeout: 3), "the unlock modal must not be dismissable")

        // The synthetic gesture is offered explicitly, and reopening editing is
        // what clears the modal.
        let gesture = app.buttons["lock.unlock.gesture"]
        XCTAssertTrue(gesture.exists)
        gesture.click()

        let gone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: app.staticTexts["lock.modal.title"]
        )
        wait(for: [gone], timeout: 20)

        XCTAssertEqual(string(app.staticTexts["shell.lock.state"]), "Unlocked")
        XCTAssertTrue(app.staticTexts["demo.banner"].exists, "the demo banner outlives the unlock")
    }

    // MARK: - Criterion 4: the stock persona visibly disables fork-only routes

    @MainActor
    func testStockPersonaVisiblyDisablesCombosAndBehaviours() throws {
        let app = XCUIApplication()
        app.launch()

        let stockPersona = app.buttons["connect.persona.stock-zmk"]
        XCTAssertTrue(stockPersona.waitForExistence(timeout: 30))
        stockPersona.click()
        app.buttons["connect.demo.start"].click()

        XCTAssertTrue(app.staticTexts["demo.banner"].waitForExistence(timeout: 30))

        let combosBadge = app.staticTexts["route.combos.unavailable"]
        XCTAssertTrue(combosBadge.waitForExistence(timeout: 10), "Combos must be visibly disabled on stock firmware")
        XCTAssertEqual(string(combosBadge), "Unavailable")

        let behavioursBadge = app.staticTexts["route.behaviours.unavailable"]
        XCTAssertTrue(behavioursBadge.exists, "Behaviours must be visibly disabled on stock firmware")
        XCTAssertEqual(string(behavioursBadge), "Unavailable")

        // Keymap stays available — the app degrades, it does not empty itself.
        XCTAssertFalse(app.staticTexts["route.keymap.unavailable"].exists)
        XCTAssertTrue(app.staticTexts["route.keymap.title"].isEnabled)
        XCTAssertFalse(app.staticTexts["route.combos.title"].isEnabled, "a closed route must not be selectable")

        // Graceful copy, in the open: a disabled row cannot be selected, so the
        // explanation sits beside the routes and in each row's tooltip.
        let reason = app.staticTexts["sidebar.routes.reason"]
        XCTAssertTrue(reason.exists, "a closed route must explain itself in the sidebar")
        XCTAssertTrue(
            string(reason).contains("not available"),
            "the explanation should say the routes are not available: got \(string(reason))"
        )
        XCTAssertTrue(
            string(reason).contains("answered not found"),
            "the explanation should name the probe's answer: got \(string(reason))"
        )
    }


    // MARK: - Criterion 7: the native menu bar

    @MainActor
    func testMenuBarHasAppStandardItemsAndShortcuts() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30))
        app.activate()

        let menuBar = app.menuBars

        // App menu: About and Quit.
        let appMenu = menuBar.menuBarItems["Tempered"]
        XCTAssertTrue(appMenu.waitForExistence(timeout: 10), "the app menu should be named after the app")
        appMenu.click()
        XCTAssertTrue(app.menuItems["About Tempered"].waitForExistence(timeout: 5), "About must be in the app menu")
        XCTAssertTrue(app.menuItems["Quit Tempered"].exists, "Quit must be in the app menu")
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])

        // Edit menu: the basics. Undo/Redo titles are dynamic ("Undo Typing"),
        // so they are matched by prefix; cut/copy/paste/select all are stable.
        let editMenu = menuBar.menuBarItems["Edit"]
        XCTAssertTrue(editMenu.waitForExistence(timeout: 5), "a native app has an Edit menu")
        editMenu.click()

        let undo = app.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Undo'")).firstMatch
        let redo = app.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Redo'")).firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "Undo should be in the Edit menu")
        XCTAssertTrue(redo.exists, "Redo should be in the Edit menu")
        for item in ["Cut", "Copy", "Paste", "Select All"] {
            XCTAssertTrue(app.menuItems[item].exists, "\(item) should be in the Edit menu")
        }
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
    }
}
