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
/// Entering Demo Mode and leaving it are one test method, not two: leaving is the
/// second half of the same click, and a second app launch to press one more
/// button bought no assertion.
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
    ///
    /// A condition rather than an element, so it goes through
    /// `UITestSupport`'s poll loop (`waitUntil`) like every other wait in the
    /// suite: the run loop has to be pumped for the automation session to answer
    /// the next query, and a `Thread.sleep` here would stop it being serviced.
    private func waitForSerialListing(in app: XCUIApplication, timeout: TimeInterval = 30) -> Bool {
        let portRows = app.staticTexts.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "connect.transport.usb.port.")
        )
        let empty = app.staticTexts["connect.transport.usb.empty"]
        return waitUntil(timeout: timeout) { portRows.count > 0 || empty.exists }
    }

    // MARK: - Criterion 1: first run is the connect screen

    @MainActor
    func testFirstLaunchShowsTheConnectScreenWithDemoModeAndTransportSections() throws {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(
            waitUntilExists(app.windows.firstMatch, timeout: 30),
            "Tempered should open a native window"
        )
        // A restored window frame that lands off the display makes every element
        // sit at a negative coordinate, which reads as a timeout rather than as a
        // misplaced window. Name it here instead of leaving it to the next
        // assertion that happens to time out.
        if let note = UITestSupport.windowPlacementNote(app) { XCTFail(note) }
        XCTAssertTrue(waitUntilExists(app.staticTexts["app.title"], timeout: 10))
        XCTAssertTrue(app.staticTexts["app.tagline"].exists)
        XCTAssertTrue(app.staticTexts["app.version"].exists)

        // Demo Mode is offered immediately.
        let startDemo = app.buttons["connect.demo.start"]
        XCTAssertTrue(waitUntilExists(startDemo, timeout: 10), "the connect screen should offer Demo Mode")
        XCTAssertTrue(startDemo.isEnabled)

        // Bluetooth LE is live since ticket 17, and honest about not having
        // scanned yet: a first run shows a button, not a permission prompt and
        // not a list of devices it never looked for.
        let bleStatus = app.staticTexts["connect.transport.ble.status"]
        XCTAssertTrue(waitUntilExists(bleStatus, timeout: 10), "the BLE transport section should be present")
        XCTAssertEqual(string(bleStatus), "Not scanning")
        let scan = app.buttons["connect.transport.ble.scan"]
        XCTAssertTrue(scan.exists, "the BLE section must offer a scan")
        XCTAssertTrue(scan.isEnabled, "scanning needs no permission until the button is pressed")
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

        // The two paragraphs that used to sit under each header are behind a "?"
        // now, so neither is on screen until one is asked for. What answers
        // without a click is the pill above and the empty-state sentence asserted
        // above — that is the split `TransportHelpTests` pins.
        XCTAssertFalse(app.staticTexts["connect.transport.ble.copy"].exists)
        XCTAssertFalse(app.staticTexts["connect.transport.usb.copy"].exists)
    }

    // MARK: - The "?" beside each transport

    /// The explanation is behind a click by design, so the control that hides it
    /// has to be a control: a labelled button, openable and closable without a
    /// mouse, whose popover says the paragraph the section used to print.
    ///
    /// The keyboard half is asserted the only way XCUITest can: Escape closes the
    /// popover (the system's own dismissal, not a mouse click), and the popover's
    /// own Close button is a button — so neither opening nor dismissing the
    /// explanation depends on a pointer being present.
    @MainActor
    func testTheQuestionMarkExplainsEachTransportOnDemand() throws {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(waitUntilExists(app.buttons["connect.demo.start"], timeout: 30))
        if let note = UITestSupport.windowPlacementNote(app) { XCTFail(note) }

        // A glyph is not a name: the control must announce what it explains, and
        // the two controls must be distinguishable from each other.
        let bleHelp = app.buttons["connect.transport.ble.help"]
        XCTAssertTrue(waitUntilExists(bleHelp, timeout: 10), "the BLE section must offer its explanation")
        XCTAssertEqual(bleHelp.elementType, .button, "the \"?\" must be a button, not a drawn glyph")
        XCTAssertTrue(bleHelp.isEnabled)
        XCTAssertEqual(bleHelp.label, "How Bluetooth LE works", "VoiceOver must hear the question, not the character")

        // Closed to begin with — the fact is the pill, the explanation is the
        // click.
        XCTAssertFalse(app.staticTexts["connect.transport.ble.copy"].exists)
        XCTAssertEqual(string(app.staticTexts["connect.transport.ble.status"]), "Not scanning")

        bleHelp.click()

        let bleCopy = app.staticTexts["connect.transport.ble.copy"]
        XCTAssertTrue(waitUntilExists(bleCopy, timeout: 10), "the \"?\" must open the explanation")
        let bleExplanation = string(bleCopy)
        XCTAssertTrue(
            bleExplanation.contains("ZMK Studio service"),
            "the explanation must say the scan is filtered on the Studio service: got \(bleExplanation)"
        )
        XCTAssertTrue(
            bleExplanation.contains("System Settings"),
            "the explanation must say where to pair the keyboard: got \(bleExplanation)"
        )

        // Escape dismisses it: the pointer is not the only way out.
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        XCTAssertTrue(waitUntilGone(bleCopy, timeout: 5), "Escape must close the explanation")

        // The USB section explains its own transport, and its Close button is a
        // control, not a decoration.
        let usbHelp = app.buttons["connect.transport.usb.help"]
        XCTAssertTrue(usbHelp.exists, "the USB section must offer its explanation")
        XCTAssertEqual(usbHelp.elementType, .button)
        XCTAssertEqual(usbHelp.label, "How USB serial works")
        XCTAssertNotEqual(bleHelp.label, usbHelp.label, "two identical labels would be one control twice")

        XCTAssertFalse(app.staticTexts["connect.transport.usb.copy"].exists)
        let usbStatus = app.staticTexts["connect.transport.usb.status"]
        XCTAssertTrue(usbStatus.exists, "the pill answers without opening anything")
        XCTAssertTrue(waitForSerialListing(in: app), "the serial section still reaches an answer with its copy hidden")

        usbHelp.click()

        let usbCopy = app.staticTexts["connect.transport.usb.copy"]
        XCTAssertTrue(waitUntilExists(usbCopy, timeout: 10), "the \"?\" must open the explanation")
        XCTAssertTrue(
            string(usbCopy).contains("CDC-ACM"),
            "the explanation must say what the section lists: got \(string(usbCopy))"
        )

        let close = app.buttons["connect.transport.usb.copy.close"]
        XCTAssertTrue(close.exists, "the popover must be dismissable by a control, not only by clicking away")
        close.click()
        XCTAssertTrue(waitUntilGone(usbCopy, timeout: 5), "Close must close the explanation")

        // The empty-state sentence is the one thing that never moved behind the
        // "?": a first run learns its answer with no click at all.
        if app.staticTexts["connect.transport.usb.empty"].exists {
            XCTAssertTrue(string(app.staticTexts["connect.transport.usb.empty"]).contains("No serial devices found"))
        }
    }

    // MARK: - The failure a dropped link leaves at the top

    /// The shape of the top-level failure block on a session that has not failed:
    /// nothing is claimed, and nothing offers a Reconnect.
    ///
    /// The positive half — a real transport failure rendering `connect.failure`
    /// and an enabled `connect.reconnect` at the top — cannot be driven from here.
    /// Producing it means a live link dying: a keyboard on the end of a cable or a
    /// radio, which the harness does not have, and the alternatives (a launch flag
    /// or a test-only failure state) would be a second connect path in the app
    /// purely for a test. The session half is already proven where it can be —
    /// `SerialSessionConnectTests.testAnUnplugIsAVisibleFailureWithReconnectOffered`
    /// and `BLESessionConnectTests` pin the message and the reconnect target, and
    /// this screen renders exactly those two values.
    @MainActor
    func testAnUnfailedConnectScreenClaimsNoFailureAndOffersNoReconnect() throws {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(waitUntilExists(app.staticTexts["app.title"], timeout: 30))
        if let note = UITestSupport.windowPlacementNote(app) { XCTFail(note) }

        XCTAssertFalse(app.staticTexts["connect.failure"].exists, "nothing has failed yet")
        XCTAssertFalse(app.buttons["connect.reconnect"].exists, "there is nothing to reconnect to yet")
        // A Demo Mode start that failed is explained in the demo card, not here,
        // and there is no failed demo either.
        XCTAssertFalse(app.staticTexts["connect.demo.error"].exists)

        let startDemo = app.buttons["connect.demo.start"]
        XCTAssertTrue(startDemo.exists)
        XCTAssertTrue(startDemo.isEnabled, "an empty failure block must not disable the screen's primary action")
    }

    // MARK: - Criteria 1 and 2: Your Keyboard leads, Demo is one compact card

    /// The screen's shape: the real transports first, Demo underneath as a single
    /// compact card whose three personas are behind a picker beside one button.
    ///
    /// The order is asserted by the two sections' frames, because that is the only
    /// way a rendering test can see it; the card's *content* is asserted on the
    /// identifiers `DemoCard` gives it, and the persona rows it replaced are
    /// asserted **gone** — a test that only checked the picker exists would pass on
    /// a screen that grew the picker without losing the list.
    @MainActor
    func testYourKeyboardLeadsAndTheDemoCardIsOneCompactLine() throws {
        let app = XCUIApplication()
        app.launch()

        let keyboardHeader = app.staticTexts["connect.transports.header"]
        XCTAssertTrue(waitUntilExists(keyboardHeader, timeout: 30), "the real transports must be on the first screen")
        if let note = UITestSupport.windowPlacementNote(app) { XCTFail(note) }
        XCTAssertEqual(string(keyboardHeader), "YOUR KEYBOARD")

        let demoCopy = app.staticTexts["connect.demo.copy"]
        XCTAssertTrue(demoCopy.exists, "the demo card must still say what it is")
        XCTAssertEqual(string(app.staticTexts["connect.demo.eyebrow"]), "DEMO MODE")

        // Criterion 1: Your Keyboard above Demo. The BLE panel's own status pill is
        // the transports section's first element and the copy is the card's, so
        // their frames answer the question without depending on a scroll position.
        let bleStatus = app.staticTexts["connect.transport.ble.status"]
        XCTAssertTrue(bleStatus.exists)
        XCTAssertLessThan(
            bleStatus.frame.minY, demoCopy.frame.minY,
            "the keyboard section must render above the demo card"
        )
        XCTAssertLessThan(
            keyboardHeader.frame.minY, demoCopy.frame.minY,
            "the YOUR KEYBOARD heading must render above the demo card"
        )

        // Criterion 2: one line of copy. A single sentence, no wrap in the string,
        // and short enough to be the line the card spends rather than a paragraph.
        let copy = string(demoCopy)
        XCTAssertFalse(copy.isEmpty)
        XCTAssertFalse(copy.contains("\n"), "the card's copy is one line: got \(copy)")
        XCTAssertLessThan(copy.count, 90, "the card's copy is a line, not the paragraph the persona rows were: got \(copy)")

        // …and no three-row persona list: the rows are gone, and their copy with
        // them.
        for id in ["temper", "locked-temper", "stock-zmk"] {
            XCTAssertFalse(
                app.buttons["connect.persona.\(id)"].exists,
                "the persona rows were replaced by the picker; connect.persona.\(id) must be gone"
            )
        }
        for option in ["Temper, freshly booted", "Stock ZMK Studio"] {
            XCTAssertFalse(app.staticTexts[option].exists, "\(option) belongs behind the picker, not on the card")
        }

        // The personas are still all reachable — one picker, then one button.
        let picker = app.popUpButtons[UITestSupport.demoPersonaPicker]
        XCTAssertTrue(waitUntilExists(picker, timeout: 10), "the personas must be one picker on the card")
        XCTAssertTrue(picker.isEnabled)
        XCTAssertEqual(picker.value as? String, "Temper", "the picker starts on the Temper persona")

        let startDemo = app.buttons[UITestSupport.demoStart]
        XCTAssertTrue(startDemo.exists, "the card offers its one button")
        XCTAssertTrue(startDemo.isEnabled)
        XCTAssertEqual(startDemo.label, "Enter Demo Mode")
        XCTAssertGreaterThan(
            startDemo.frame.minX, picker.frame.minX,
            "the picker sits beside the button"
        )

        // Every persona is in the picker, by the title the picker shows it under.
        picker.click()
        for title in ["Temper", "Temper, freshly booted", "Stock ZMK Studio"] {
            XCTAssertTrue(
                waitUntilExists(app.menuItems[title], timeout: 10),
                "the picker must offer \(title)"
            )
        }
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
    }

    // MARK: - Criteria 2 and 4: Demo Mode runs the shell under a banner
    // (and leaving it is the second half of the same click)

    @MainActor
    func testEnteringDemoModeShowsTheBannerAndAllThreeRoutesThenLeavingReturns() throws {
        let app = XCUIApplication()
        app.launch()

        let startDemo = app.buttons["connect.demo.start"]
        XCTAssertTrue(waitUntilExists(startDemo, timeout: 30))
        startDemo.click()

        // The demo banner is the hard requirement: a synthetic device is never
        // mistakable for the user's keyboard.
        let banner = app.staticTexts["demo.banner"]
        XCTAssertTrue(waitUntilExists(banner, timeout: 30), "entering Demo Mode must show the demo banner")
        XCTAssertEqual(string(banner), "Demo Mode")

        let bannerDetail = app.staticTexts["demo.banner.detail"]
        XCTAssertTrue(bannerDetail.exists)
        XCTAssertTrue(
            string(bannerDetail).contains("not your keyboard"),
            "the banner must say the device is synthetic: got \(string(bannerDetail))"
        )

        // The shell, with the Temper persona's three routes all open.
        let keymap = app.staticTexts["route.keymap.title"]
        XCTAssertTrue(waitUntilExists(keymap, timeout: 10))
        XCTAssertTrue(app.staticTexts["route.combos.title"].exists)
        XCTAssertTrue(app.staticTexts["route.behaviours.title"].exists)
        XCTAssertFalse(app.staticTexts["route.combos.unavailable"].exists, "the Temper opens the Combos route")
        XCTAssertFalse(app.staticTexts["route.behaviours.unavailable"].exists)
        XCTAssertFalse(app.staticTexts["sidebar.editor.reason"].exists, "nothing is closed on the fork")
        for route in ["keymap", "combos", "behaviours"] {
            XCTAssertTrue(
                app.staticTexts["route.\(route).title"].isEnabled,
                "\(route) should be selectable on the Temper"
            )
        }

        // Criterion 1: the sidebar opens with Session and then Editor, in that
        // order on screen — not merely in the model. The two headings are read by
        // their vertical position, which is the one fact a screenshot would show.
        let sessionHeading = app.staticTexts["sidebar.section.session"]
        let editorHeading = app.staticTexts["sidebar.section.editor"]
        XCTAssertTrue(waitUntilExists(sessionHeading, timeout: 10), "the sidebar has a Session section")
        XCTAssertTrue(editorHeading.exists, "and an Editor section")
        // A section heading's string is its *label*: a `Text` in a `List` section
        // header publishes an empty value, unlike the `Text`s the helper reads.
        XCTAssertEqual(sessionHeading.label, "Session")
        XCTAssertEqual(editorHeading.label, "Editor")
        XCTAssertLessThan(
            sessionHeading.frame.minY,
            editorHeading.frame.minY,
            "Session must be drawn above Editor"
        )

        // Criterion 2: the retired word is gone from the chrome, and the section
        // that holds the routes is the one called Editor.
        XCTAssertEqual(
            app.staticTexts.matching(NSPredicate(format: "value == %@ OR label == %@", "Routes", "Routes")).count,
            0,
            "no user-facing copy says \"Routes\" any more"
        )
        XCTAssertGreaterThan(
            keymap.frame.minY,
            editorHeading.frame.minY,
            "the routes sit under the Editor heading, not above it"
        )

        // The session facts come from the device, not from the UI.
        XCTAssertEqual(string(app.staticTexts["sidebar.device-name"]), "RanTemper")

        // Criterion 3: the toolbar's lock read-out is gone, and the lock is still
        // stated twice on an unlocked editor — in the Session section and in the
        // route header. Both say *unlocked*, rather than going quiet.
        XCTAssertFalse(app.staticTexts["shell.lock.state"].exists, "the top-right lock indicator is gone")
        XCTAssertEqual(string(app.staticTexts["sidebar.lock"]), "Unlocked — editing enabled")
        XCTAssertEqual(string(app.staticTexts["detail.lock"]), "Unlocked")

        // Leaving: the banner belongs to the session, not to the app.
        app.buttons["demo.leave"].click()

        XCTAssertTrue(waitUntilExists(app.buttons["connect.demo.start"], timeout: 10))
        XCTAssertFalse(app.staticTexts["demo.banner"].exists, "the banner belongs to the session, not to the app")
    }

    // MARK: - Criterion 3: the unlock modal is non-dismissable

    @MainActor
    func testLockedDemoExplainsStudioUnlockAndTheSyntheticGestureReopensEditing() throws {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(waitUntilExists(app.buttons[UITestSupport.demoStart], timeout: 30))
        XCTAssertTrue(
            chooseDemoPersona("Temper, freshly booted", in: app),
            "the picker must be able to choose the locked Temper"
        )
        app.buttons[UITestSupport.demoStart].click()

        let title = app.staticTexts["lock.modal.title"]
        XCTAssertTrue(waitUntilExists(title, timeout: 30), "a locked session must open the unlock modal")

        let explanation = app.staticTexts["lock.modal.explanation"]
        XCTAssertTrue(explanation.exists)
        XCTAssertTrue(
            string(explanation).lowercased().contains("studio_unlock"),
            "the modal must explain the studio_unlock key in plain language"
        )

        // Non-dismissable: Esc must not close it.
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        XCTAssertTrue(waitUntilExists(title, timeout: 3), "the unlock modal must not be dismissable")

        // The synthetic gesture is offered explicitly, and reopening editing is
        // what clears the modal.
        let gesture = app.buttons["lock.unlock.gesture"]
        XCTAssertTrue(gesture.exists)
        gesture.click()

        XCTAssertTrue(waitUntilGone(app.staticTexts["lock.modal.title"], timeout: 20))

        // Criterion 3: the toolbar read-out is gone, and the lock is still stated
        // where it belongs — the Session section and the route header now say the
        // keyboard is unlocked.
        XCTAssertFalse(app.staticTexts["shell.lock.state"].exists, "the top-right lock indicator is gone")
        XCTAssertEqual(string(app.staticTexts["sidebar.lock"]), "Unlocked — editing enabled")
        XCTAssertEqual(string(app.staticTexts["detail.lock"]), "Unlocked")
        XCTAssertTrue(app.staticTexts["demo.banner"].exists, "the demo banner outlives the unlock")
    }

    // MARK: - Criterion 4: the stock persona visibly disables fork-only routes

    @MainActor
    func testStockPersonaVisiblyDisablesCombosAndBehaviours() throws {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(waitUntilExists(app.buttons[UITestSupport.demoStart], timeout: 30))
        XCTAssertTrue(
            chooseDemoPersona("Stock ZMK Studio", in: app),
            "the picker must be able to choose the stock ZMK Studio persona"
        )
        app.buttons[UITestSupport.demoStart].click()

        XCTAssertTrue(waitUntilExists(app.staticTexts["demo.banner"], timeout: 30))

        let combosBadge = app.staticTexts["route.combos.unavailable"]
        XCTAssertTrue(waitUntilExists(combosBadge, timeout: 10), "Combos must be visibly disabled on stock firmware")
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
        let reason = app.staticTexts["sidebar.editor.reason"]
        XCTAssertTrue(reason.exists, "a closed route must explain itself in the sidebar")
        XCTAssertTrue(
            string(reason).contains("not available"),
            "the explanation should say the routes are not available: got \(string(reason))"
        )
        XCTAssertTrue(
            string(reason).contains("answered not found"),
            "the explanation should name the probe's answer: got \(string(reason))"
        )
        XCTAssertFalse(
            string(reason).lowercased().contains("route"),
            "the retired word is not in the sidebar's own copy: got \(string(reason))"
        )
    }


    // MARK: - Criterion 7: the native menu bar

    @MainActor
    func testMenuBarHasAppStandardItemsAndShortcuts() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(waitUntilExists(app.windows.firstMatch, timeout: 30))
        app.activate()

        let menuBar = app.menuBars

        // App menu: About and Quit.
        let appMenu = menuBar.menuBarItems["Tempered"]
        XCTAssertTrue(waitUntilExists(appMenu, timeout: 10), "the app menu should be named after the app")
        appMenu.click()
        XCTAssertTrue(waitUntilExists(app.menuItems["About Tempered"], timeout: 5), "About must be in the app menu")
        XCTAssertTrue(app.menuItems["Quit Tempered"].exists, "Quit must be in the app menu")
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])

        // Edit menu: the basics. Undo/Redo titles are dynamic ("Undo Typing"),
        // so they are matched by prefix; cut/copy/paste/select all are stable.
        let editMenu = menuBar.menuBarItems["Edit"]
        XCTAssertTrue(waitUntilExists(editMenu, timeout: 5), "a native app has an Edit menu")
        editMenu.click()

        let undo = app.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Undo'")).firstMatch
        let redo = app.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Redo'")).firstMatch
        XCTAssertTrue(waitUntilExists(undo, timeout: 5), "Undo should be in the Edit menu")
        XCTAssertTrue(redo.exists, "Redo should be in the Edit menu")
        for item in ["Cut", "Copy", "Paste", "Select All"] {
            XCTAssertTrue(app.menuItems[item].exists, "\(item) should be in the Edit menu")
        }
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
    }
}
