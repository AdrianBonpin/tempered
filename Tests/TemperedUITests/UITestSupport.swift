import AppKit
import XCTest

/// The plumbing the UI suite shares: the one launch that opens Demo Mode, and
/// waits that cost what the app costs rather than what XCTest's poll interval
/// costs.
///
/// Nothing here asserts a behaviour. The assertions stay in the test that owns
/// them, on the accessibility identifiers of the elements they name.
enum UITestSupport {
    /// The app's UI test affordance (`UITestLaunch` in `Sources/Tempered/App`):
    /// `--ui-test-demo <persona-id>` asks the app to open Demo Mode on launch.
    ///
    /// It is not a second connect path — the app calls the same
    /// `EditorSession.startDemo` the connect screen's button calls, so the
    /// handshake and the Capability Probe are the real ones. It exists so a test
    /// that only cares about the *editor* does not pay for the connect screen's
    /// render, its element query and its click once per test method.
    ///
    /// No test may use it to prove the connect screen: that screen is the first
    /// screen of every ordinary `launch()`, which is what
    /// `LaunchUITests`/`AppShellUITests` assert by launching with no arguments.
    static let demoArgument = "--ui-test-demo"

    /// The second affordance: `--ui-test-document-directory <path>` points Export and
    /// Import at a directory instead of a native panel (`UITestLaunch`,
    /// `KeymapArchiveFiles` in `Sources/Tempered/App`).
    ///
    /// An `NSSavePanel` is not drivable from XCUITest — its UI is drawn by an
    /// out-of-process service, so its Save button is not a click this test can make —
    /// so `DocumentRoundTripUITests` uses this to run the rail's own Export and Import
    /// over a real session. It is inert unless the launch also asked for Demo Mode.
    static let documentDirectoryArgument = "--ui-test-document-directory"

    /// The third: `--ui-test-profile-directory <path>` points the **Profiles store** at a
    /// directory instead of the app's own Application Support folder (`UITestLaunch`,
    /// `ProfileStore.app`). A profile the suite saves is a file of the person's own data, so
    /// a UI run writes it to a directory the run names — and a test that asserts the empty
    /// state starts from an empty one. Inert the same way: honoured only with Demo Mode.
    static let profileDirectoryArgument = "--ui-test-profile-directory"

    /// The two first-run affordances (`UITestLaunch`). `--ui-test-onboarding` asks for the
    /// first-run flow over a store of its own; `--ui-test-skip-onboarding` asks a launch
    /// that must land on the connect screen not to meet the flow first. They exist as a
    /// pair because the flow's own UI test must launch *without* `--ui-test-demo` (the flow
    /// is the connect screen's predecessor), while every test that proves the connect
    /// screen itself must not be covered by a sheet on a clean Mac.
    static let onboardingArgument = "--ui-test-onboarding"
    static let skipOnboardingArgument = "--ui-test-skip-onboarding"

    /// The demo card's persona picker, and its one button: the two controls that
    /// replaced the connect screen's three persona rows (ticket 03).
    ///
    /// The identifiers are the app's own (`DemoCard.pickerIdentifier` and
    /// friends), spelled here because a UI-test target cannot import the app
    /// module — `ConnectScreenModelTests` pins them on the app side, so the two
    /// copies cannot drift apart silently.
    static let demoPersonaPicker = "connect.demo.persona"
    static let demoStart = "connect.demo.start"

    /// How often a wait re-reads the element. XCTest's own `waitForExistence`
    /// re-evaluates about once a second, so every such wait costs a second even
    /// when the element was already there — and a flow makes a dozen of them.
    /// Reading `exists` directly, four times a second, converges in at most
    /// 0.25 s while keeping the caller's generous ceiling: a loaded machine that
    /// needs four seconds for a snapshot still gets its four seconds.
    static let pollInterval: TimeInterval = 0.25

    /// Why the app's window placement is a *diagnostic* and not a guess.
    ///
    /// macOS restores the window frame the app saved last time — correct
    /// behaviour for a Mac app, and a trap for XCUITest: a restored frame that
    /// lands off the display makes every element sit at a negative coordinate and
    /// the app report itself unavailable, which surfaces as a mysterious "app is
    /// either unresponsive or taking too long to snapshot" (or a wait that times
    /// out on a button that is plainly on screen) rather than as "the window is in
    /// the wrong place". It is environment, not code, and it is worth naming in
    /// one sentence instead of costing an afternoon.
    static let windowFrameKey =
        "NSWindow Frame SwiftUI.WindowGroup<Tempered.RootView>-1-AppWindow-1"

    /// `nil` when the app's window is on screen, or a sentence to fail with when
    /// it is not.
    ///
    /// Deliberately conservative: no display information means no verdict (a
    /// headless runner is not a broken window), and half the window has to be on
    /// one display. That is loose enough never to fire on a legitimately placed
    /// window and tight enough to catch a restored frame that landed elsewhere.
    @MainActor
    static func windowPlacementNote(_ app: XCUIApplication) -> String? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }
        let window = app.windows.firstMatch
        guard window.exists else {
            return "Tempered has no window: the app did not finish launching."
        }
        let frame = window.frame
        let area = frame.width * frame.height
        guard area > 0 else {
            return "Tempered's window has an empty frame (\(frame))."
        }
        let onScreen = screens.reduce(CGFloat(0)) { best, screen in
            let overlap = screen.frame.intersection(frame)
            guard !overlap.isNull else { return best }
            return max(best, overlap.width * overlap.height)
        }
        guard onScreen < area / 2 else { return nil }
        return """
        Tempered's window is not on screen: frame \(frame), displays \(screens.map(\.frame)). \
        macOS restores the frame the app saved last time, and a frame that lands off the \
        display makes XCUITest see every element at a negative coordinate and the app busy — \
        which reads as a timeout rather than as a misplaced window. Reset it with: \
        defaults delete com.adrianbonpin.tempered \"\(windowFrameKey)\" — then re-run.
        """
    }
}

extension XCUIApplication {
    /// Launches the app so that it opens Demo Mode against `persona` on launch.
    ///
    /// `persona` is a `DemoDeviceOption.id` — `temper`, `locked-temper` or
    /// `stock-zmk` — the same ids the connect screen's demo picker lists. A test
    /// that needs the connect screen uses `launch()` with no arguments instead.
    ///
    /// `documentDirectory` is `DocumentRoundTripUITests`' one addition: a path Export
    /// and Import use instead of a native panel. `nil` — every other test in the suite
    /// — leaves the real panels in place.
    ///
    /// `profileDirectory` is the same kind of addition for the **Profiles store**
    /// (`--ui-test-profile-directory`): a test that saves a profile must not write into the
    /// store of whoever is using the Mac, and a test that asserts the empty state cannot run
    /// against a store an earlier run filled. `nil` leaves the app's own Application Support
    /// folder in place.
    ///
    /// The window placement is checked as the app comes up, so a restored frame
    /// that landed off the display fails in one sentence instead of as a timeout
    /// in whichever assertion happens to be first (`UITestSupport.windowPlacementNote`).
    @MainActor
    static func demo(
        _ persona: String,
        documentDirectory: String? = nil,
        profileDirectory: String? = nil
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [UITestSupport.demoArgument, persona]
        if let documentDirectory {
            app.launchArguments += [UITestSupport.documentDirectoryArgument, documentDirectory]
        }
        if let profileDirectory {
            app.launchArguments += [UITestSupport.profileDirectoryArgument, profileDirectory]
        }
        app.launch()
        if let note = UITestSupport.windowPlacementNote(app) { XCTFail(note) }
        return app
    }

    /// Launches the app on the **connect screen**, with the first-run flow suppressed.
    ///
    /// This is the ordinary launch (`no --ui-test-demo`), plus the one thing a test needs
    /// from the first-run state: that a clean Mac's first run does not put a sheet over the
    /// screen the test is asserting on. It starts no session and changes no other behaviour,
    /// so the connect screen's own controls are exactly what a person sees after finishing
    /// the flow.
    @MainActor
    static func connectScreen() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [UITestSupport.skipOnboardingArgument]
        app.launch()
        if let note = UITestSupport.windowPlacementNote(app) { XCTFail(note) }
        return app
    }

    /// Launches the app into the **first-run flow**, over a store of its own and with no
    /// session started: the one launch that may not use `--ui-test-demo`, because the flow
    /// covers the connect screen and the test has to drive it away.
    @MainActor
    static func firstRun() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [UITestSupport.onboardingArgument]
        app.launch()
        if let note = UITestSupport.windowPlacementNote(app) { XCTFail(note) }
        return app
    }
}

extension XCTestCase {
    /// Chooses a persona from the connect screen's demo card picker, by the title
    /// the picker shows it under.
    ///
    /// The three personas used to be three rows (`connect.persona.<id>`), which a
    /// test could click directly. They are one `Picker` now (ticket 03), so a
    /// choice is the picker's click and then the menu row's — the same two clicks a
    /// person makes. Returns whether the picker ended up showing `title`, so a
    /// caller asserts once rather than guessing.
    @discardableResult
    func chooseDemoPersona(_ title: String, in app: XCUIApplication, timeout: TimeInterval = 15) -> Bool {
        let picker = app.popUpButtons[UITestSupport.demoPersonaPicker]
        guard waitUntilExists(picker, timeout: timeout), picker.isEnabled else { return false }

        picker.click()

        let row = app.menuItems[title]
        guard waitUntilExists(row, timeout: timeout) else { return false }
        row.click()

        return waitUntil(timeout: timeout) { (picker.value as? String) == title }
    }

    /// Opens the document rail, which every session starts with **collapsed**.
    ///
    /// The owner's layout note: the canvas is what the editor is for, so a session opens with
    /// the rail away and one toolbar click brings it back. Every test that presses a rail verb
    /// therefore starts here rather than assuming the rail is on screen — and the toggle is
    /// asserted to be there whether or not the rail is, because it is the only way back.
    ///
    /// Returns whether `rail.export` is on screen afterwards, which is the rail's own proof that
    /// it opened. Nothing is clicked when the rail is already open, so a test can call this to
    /// say "the rail is open" rather than "toggle it".
    @discardableResult
    func openDocumentRail(in app: XCUIApplication, timeout: TimeInterval = 15) -> Bool {
        let toggle = app.buttons["shell.rail.toggle"]
        guard waitUntilExists(toggle, timeout: timeout) else { return false }
        if !app.buttons["rail.export"].exists {
            toggle.click()
        }
        return waitUntilExists(app.buttons["rail.export"], timeout: timeout)
    }

    /// Waits, by polling, for `element` to exist. Returns whether it did.
    ///
    /// Same generous ceiling as `waitForExistence`, up to four times faster to
    /// notice a change, and no slower to give up.
    @discardableResult
    func waitUntilExists(_ element: XCUIElement, timeout: TimeInterval = 30) -> Bool {
        waitUntil(timeout: timeout) { element.exists }
    }

    /// Waits, by polling, for `element` to stop existing — the shape of "the
    /// modal closed" and "the editor went away".
    @discardableResult
    func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 30) -> Bool {
        waitUntil(timeout: timeout) { !element.exists }
    }

    /// Waits, by polling, for a static text's accessibility **value** to become
    /// `expected`.
    @discardableResult
    func waitUntilValue(_ element: XCUIElement, is expected: String, timeout: TimeInterval = 30) -> Bool {
        waitUntil(timeout: timeout) { (element.value as? String) == expected }
    }

    /// Waits, by polling, for a button's label to become `expected`.
    @discardableResult
    func waitUntilLabel(_ element: XCUIElement, is expected: String, timeout: TimeInterval = 30) -> Bool {
        waitUntil(timeout: timeout) { element.label == expected }
    }

    /// Waits, by polling, for a static text's accessibility **value** to begin with
    /// `prefix` — for a sentence whose tail depends on the keyboard's own counts
    /// (`KeymapArchiveOutcome.headline`), where the part the test means is the part
    /// it can name and not the numbers beside it.
    @discardableResult
    func waitUntilValue(
        _ element: XCUIElement,
        beginsWith prefix: String,
        timeout: TimeInterval = 30
    ) -> Bool {
        waitUntil(timeout: timeout) { (element.value as? String)?.hasPrefix(prefix) == true }
    }

    /// The poll loop every wait above goes through, and the one a call site with
    /// its own settling condition uses directly (`AppShellUITests` waits for the
    /// serial section to settle into either of two shapes, which is not "exists").
    ///
    /// The run loop is pumped between reads rather than slept on: a synchronised
    /// `Thread.sleep` would stop this process from servicing the automation
    /// session the next `exists` needs.
    func waitUntil(timeout: TimeInterval = 30, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if condition() { return true }
            if Date() >= deadline { return false }
            RunLoop.current.run(until: Date().addingTimeInterval(UITestSupport.pollInterval))
        }
    }
}
