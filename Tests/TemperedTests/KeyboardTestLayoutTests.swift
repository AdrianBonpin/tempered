import AppKit
import SwiftUI
import XCTest
@testable import Tempered

/// The Keyboard Test route's layout, measured where it broke: inside a `NavigationSplitView`
/// whose detail pane it is.
///
/// The window it blanked was not a drawing bug. `NavigationSplitView` asks its detail column
/// how tall it would like to be — and how tall it *must* be, which it asks by proposing the
/// column a near-zero width — and it lays itself out around the answer. The Keyboard Test
/// route answered the first question with an unbounded height (a `Spacer` and a flexible
/// `GeometryReader` both do) and the second with thousands of points, because at that narrow
/// width its sentences wrap into a column that tall. The split view then measured
/// `{0, -2380}` by `{1512, 5873}` in a 1512 × 949 window: everything was drawn, thousands of
/// points above the window, and the window looked blank while the app was perfectly alive.
///
/// This is the seam that can see it. The route is deliberately absent from Demo Mode, so
/// XCUITest cannot open it and no pure test can lay a view out; what is left is to host the
/// real view in an `NSHostingView` and ask it what it did. Before the fix that answer was a
/// fitting height of 5771 points for an 800-point pane.
///
/// The second defect this file pins is the one the owner reported from hardware once the route
/// was visible: the keyboard **jumped and rescaled on every keypress**. The canvas is drawn
/// fitted to the room the column gives it, so a status card or a footer that sized itself to its
/// own copy handed the canvas a different height per state. The regions are fixed boxes now
/// (`KeyboardTestLayout`), and these tests measure the real view to prove the canvas's rectangle
/// is the same in every state that can be on screen around it.
@MainActor
final class KeyboardTestLayoutTests: XCTestCase {
    /// The pane the split view is given, and the ceiling a healthy answer stays under: a
    /// column that asks for more than its own pane is the defect, whatever the number.
    private static let pane = CGSize(width: 1200, height: 800)

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// The split view the route lives in fits the pane it is given.
    func testTheKeyboardTestRouteDoesNotInflateTheSplitViewItIsDrawnIn() {
        let host = NSHostingView(
            rootView: NavigationSplitView {
                // The sidebar's shape, not its content: what the detail column is measured
                // against is a split view with two columns, as the editor shell has.
                List { Text("Session") }
            } detail: {
                KeyboardTestView(session: EditorSession())
                    .temperTheme()
            }
        )

        // The frame and the layout pass are what make the split view measure its columns at
        // all: a host with no frame answers nothing, and a host that has not laid out is
        // still holding the size it was born with.
        host.frame = NSRect(origin: .zero, size: Self.pane)
        host.layoutSubtreeIfNeeded()

        let fitting = host.fittingSize
        XCTAssertTrue(
            fitting.height.isFinite,
            "the split view asked for \(fitting.height) points of height — a proposal of infinity reached the route's rows"
        )
        XCTAssertLessThanOrEqual(
            fitting.height,
            Self.pane.height,
            """
            the split view wants to be \(fitting.height) points tall inside a \
            \(Self.pane.height)-point pane, so its detail column is asking for height that \
            does not exist and the window will be laid out around it; the Keyboard Test \
            route's column must fit the pane (`BoundedHeight`, and the minimum width its \
            copy is measured at)
            """
        )
    }

    /// The same answer when the route is measured on its own: the height it asks for is the
    /// height of its own rows, not a proposal echoed back.
    func testTheRouteAsksForTheHeightOfItsOwnRows() {
        let host = NSHostingView(rootView: KeyboardTestView(session: EditorSession()).temperTheme())
        host.frame = NSRect(origin: .zero, size: Self.pane)
        host.layoutSubtreeIfNeeded()

        let fitting = host.fittingSize
        XCTAssertTrue(fitting.height.isFinite)
        XCTAssertLessThanOrEqual(
            fitting.height,
            Self.pane.height,
            "the route alone asked for \(fitting.height) points of height in a \(Self.pane.height)-point pane"
        )
        XCTAssertGreaterThan(
            fitting.height,
            0,
            "the status card and the footer are always on screen, so the route's own height is never zero"
        )
    }

    // MARK: - The canvas stays where it was drawn

    /// The defect in one test: the footer grows a sentence per ambiguous glow, and the canvas
    /// must be drawn in the same rectangle whether nothing is glowing or three keys are.
    func testTheCanvasKeepsItsFrameAsSharedBindingNotesAppear() throws {
        let document = Self.temperDocument()
        // The keymap was read, so the surface has a canvas whether or not anything is pressed.
        let resting = KeyTestReporter.present(state: Self.observing(pressed: []), index: document.keyTestBindings)
        let glowing = KeyTestReporter.present(
            state: Self.observing(pressed: Self.ordinaryKeys),
            index: document.keyTestBindings
        )

        // The two states really are the two the owner saw: nothing to say beyond the standing
        // rule, and one shared-binding sentence per ambiguous key under it.
        XCTAssertEqual(resting.canvas?.ambiguityNotes.count, 0, resting.canvas?.accessibilityValue ?? "no canvas")
        XCTAssertEqual(
            glowing.canvas?.ambiguityNotes.count,
            Self.ordinaryKeys.count,
            "U, I and O are each bound on two layers, so each glow is ambiguous: \(glowing.canvas?.ambiguityNotes ?? [])"
        )

        let restingFrame = try XCTUnwrap(
            measure(resting, document: document).canvas,
            "the canvas never reported the room it was given"
        )
        let glowingFrame = try XCTUnwrap(measure(glowing, document: document).canvas)

        XCTAssertGreaterThan(restingFrame.height, 0, "a canvas with no height is not a measurement")
        XCTAssertEqual(
            glowingFrame,
            restingFrame,
            """
            the canvas was drawn at \(restingFrame) with nothing glowing and at \(glowingFrame) with \
            \(Self.ordinaryKeys.count) shared-binding notes — the fitted keyboard moves and rescales under the \
            person pressing keys, because the footer's copy is being handed the canvas's height
            """
        )
    }

    /// A genuinely large number of held keys scrolls the footer's strip rather than shrinking the
    /// canvas: the reserved height is the ordinary case, not a bound nobody reaches.
    func testManySharedBindingsScrollTheFooterInsteadOfMovingTheCanvas() throws {
        let document = Self.temperDocument(shared: Self.eightKeys)
        let pressed = Self.eightKeys
        let glowing = KeyTestReporter.present(state: Self.observing(pressed: pressed), index: document.keyTestBindings)
        XCTAssertEqual(glowing.canvas?.ambiguityNotes.count, pressed.count)

        let resting = KeyTestReporter.present(state: Self.observing(pressed: []), index: document.keyTestBindings)
        let measured = measure(glowing, document: document)

        XCTAssertEqual(
            try XCTUnwrap(measured.canvas),
            try XCTUnwrap(measure(resting, document: document).canvas),
            "eight held keys moved the canvas"
        )
        XCTAssertGreaterThan(
            try XCTUnwrap(measured.footerContent, "the footer never reported the height of its copy"),
            KeyboardTestLayout.footerContentHeight,
            "eight sentences fit the strip, so this test is not exercising the scroll it means to"
        )
    }

    /// The ordinary case — the owner's own three ambiguous keys — reads **in full without
    /// scrolling**, standing rule included. The budget in `KeyboardTestLayout` is only right as
    /// long as that holds for the copy that is actually there.
    func testTheOrdinaryCaseReadsWithoutScrollingTheFooter() throws {
        let document = Self.temperDocument()
        let glowing = KeyTestReporter.present(
            state: Self.observing(pressed: Self.ordinaryKeys),
            index: document.keyTestBindings
        )

        let content = try XCTUnwrap(
            measure(glowing, document: document).footerContent,
            "the footer never reported the height of its copy"
        )
        XCTAssertLessThanOrEqual(
            content,
            KeyboardTestLayout.footerContentHeight,
            """
            the footer's copy wants \(content) points inside a strip that reserves \
            \(KeyboardTestLayout.footerContentHeight), so the standing unobservable rule is below \
            the fold in the ordinary case — three ambiguous keys is the case a person actually sees
            """
        )
    }

    /// The same guarantee at the top: the status card keeps one height whatever its copy says, so
    /// a stage change while the test is open cannot move the canvas either.
    func testTheCanvasKeepsItsFrameAsTheStatusCardChanges() throws {
        let document = Self.temperDocument()
        let watching = KeyTestReporter.present(
            state: Self.observing(pressed: []),
            index: document.keyTestBindings
        )
        let confirming = KeyTestReporter.present(state: Self.confirming(), index: document.keyTestBindings)
        let seized = KeyTestReporter.present(state: Self.seized(), index: document.keyTestBindings)

        XCTAssertEqual(watching.stage, .observing)
        XCTAssertEqual(confirming.stage, .needsConfirmation)
        XCTAssertEqual(seized.stage, .seized)

        let watchingFrame = try XCTUnwrap(measure(watching, document: document).canvas)
        for (name, presentation) in [("confirming", confirming), ("seized", seized)] {
            let frame = try XCTUnwrap(measure(presentation, document: document).canvas, name)
            XCTAssertEqual(
                frame,
                watchingFrame,
                "the canvas was drawn at \(watchingFrame) while watching and at \(frame) while \(name)"
            )
        }
    }

    // MARK: - Measuring the real view

    /// What the pane measured, as `KeyboardTestPane`'s two seams report it.
    private struct Measured {
        var canvas: CGRect?
        var footerContent: CGFloat?
    }

    /// The pane hosted at the size the split view gives it, laid out, and asked where it put
    /// things — through the pane's own seams, because a hosted SwiftUI view cannot be asked for
    /// one of its subregions.
    private func measure(_ presentation: KeyTestPresentation, document: KeymapDocument?) -> Measured {
        var measured = Measured()
        let host = NSHostingView(
            rootView: KeyboardTestPane(
                presentation: presentation,
                document: document,
                keymapFailure: nil,
                pinLayer: { _ in },
                requestConsent: {},
                onCanvasFrame: { measured.canvas = $0 },
                onFooterContentHeight: { measured.footerContent = $0 }
            )
            .temperTheme()
        )
        host.frame = NSRect(origin: .zero, size: Self.pane)

        // A host lays out synchronously, but both values are reported from inside a geometry
        // pass, which is one step behind: lay out, let the run loop deliver that pass, lay out
        // again so a height that changed is reported at its settled size.
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        host.layoutSubtreeIfNeeded()
        return measured
    }

    // MARK: - Fixtures

    /// The Temper's own layout, so the canvas is fitted over the geometry a person actually
    /// sees — the fitted scale is the part that moved when the footer grew.
    private static let behaviours: [UInt32: BehaviourDescriptor] = [
        0: BehaviourDescriptor(id: 0, displayName: "Key Press", parameterKinds: [.usage]),
        2: BehaviourDescriptor(id: 2, displayName: "Transparent", parameterKinds: []),
    ]

    private static func usage(_ id: UInt32) -> UInt32 {
        HIDUsage.usage(page: HIDUsage.keyboardPage, id: id)
    }

    /// `U`, `I` and `O`: the three keys the owner's keymap binds on two layers, and therefore the
    /// keys whose presses make the footer say why two keycaps are lit.
    private static let ordinaryKeys = [
        KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x18),
        KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x0C),
        KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x12),
    ]

    /// Eight of them, for the case where a person holds more keys than the strip reserves room for.
    private static let eightKeys = [0x18, 0x0C, 0x12, 0x04, 0x05, 0x06, 0x07, 0x08].map {
        KeyTestUsage(page: HIDUsage.keyboardPage, id: UInt32($0))
    }

    /// Each usage bound on **both** layers, `&trans` everywhere else — which is what makes a press
    /// ambiguous: the test cannot tell which layer is on, so it lights every key that produces it.
    private static func temperDocument(shared usages: [KeyTestUsage] = ordinaryKeys) -> KeymapDocument {
        let total = TemperLayout.keys.count

        func bindings(atBase base: Int) -> [BindingValue] {
            (0..<total).map { position in
                let index = (position - base) / 2
                guard position >= base, (position - base) % 2 == 0, index < usages.count else {
                    return BindingValue(behaviorID: 2, param1: 0, param2: 0)
                }
                return BindingValue(behaviorID: 0, param1: Self.usage(usages[index].id), param2: 0)
            }
        }

        return KeymapDocument(
            layers: [
                KeymapLayer(id: 0, name: "KEY", bindings: bindings(atBase: 14)),
                KeymapLayer(id: 1, name: "NAV", bindings: bindings(atBase: 10)),
            ],
            availableLayers: 0,
            maxLayerNameLength: 32,
            layoutName: TemperLayout.name,
            geometry: KeymapGeometry(keys: TemperLayout.keys.map(KeyPhysicalAttributes.init)),
            behaviours: behaviours,
            modifierDisplay: .appDefault
        )
    }

    /// Watching, with these keys down.
    ///
    /// Joined over a cable rather than Bluetooth because that is the one join a state can reach
    /// without a press to confirm it — the glow, and the notes that move the footer, are the same
    /// on either link.
    private static func observing(pressed: [KeyTestUsage]) -> KeyTestState {
        var state = KeyTestState(offer: .offered(.usb(name: "RanTemper", identity: .keyboard())))
        state.apply(.access(.granted))
        state.apply(.interfaces([.usbKeyboard()]))
        state.apply(.capture(.observing(interfaceCount: 1)))
        state.apply(.pressed(pressed))
        return state
    }

    /// Two Bluetooth candidates waiting for the confirming press: a card longer than the watching
    /// one, with the keymap still on screen under it.
    private static func confirming() -> KeyTestState {
        var state = KeyTestState(offer: .offered(.bluetooth(name: "RanTemper")))
        state.apply(.access(.granted))
        state.apply(.interfaces([.bluetoothKeyboard(registryID: 8001), .bluetoothKeyboard(registryID: 8002)]))
        return state
    }

    /// Another app holds the keyboard: a card longer again, over an unlit keymap.
    private static func seized() -> KeyTestState {
        var state = observing(pressed: [])
        state.apply(.capture(.seized(deviceName: "RanTemper")))
        return state
    }
}
