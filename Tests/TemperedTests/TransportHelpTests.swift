import XCTest
@testable import Tempered

/// Pins the split the connect screen now makes: what a transport says **without**
/// being asked, and what it keeps behind its "?".
///
/// The owner's report was "too much text for the BLE and USB connection stuff, do
/// you think we can implement a way to just show on mouse click like a question
/// mark button which will open a tooltip?". Moving the paragraphs is easy; moving
/// the *right* paragraphs is the requirement, and the two rules that make it
/// safe are the ones asserted here:
///
/// 1. **The state still explains itself in the open.** The empty-state sentence
///    ("No serial devices found…") is not decoration, so it must not have ended
///    up inside the popover. If someone later folds it into the explanation, this
///    test fails rather than a first-run user staring at a blank section.
/// 2. **The explanation still explains.** The facts the sections used to state —
///    the Studio-service scan filter, the CDC-ACM port choice, the pairing step —
///    are what the "?" is for, so they must still be said somewhere, and the
///    popover is the only place left.
///
/// The identifiers are pinned too, because the UI suite and the hardware
/// verification in ticket 19 name them: `connect.transport.ble.copy` is the same
/// element it always was, now inside the popover.
final class TransportHelpTests: XCTestCase {
    /// The two sections the connect screen has. Spelled out rather than
    /// `allCases.count` alone, so a third transport cannot arrive without a
    /// decision about its explanation — it fails here first.
    private let transports: [TransportHelp] = [.bluetooth, .serial]

    func testEveryTransportHasAnExplanationAndAName() {
        XCTAssertEqual(Set(TransportHelp.allCases), Set(transports))

        for help in TransportHelp.allCases {
            XCTAssertFalse(help.title.isEmpty, "\(help.rawValue) needs a section title")
            XCTAssertFalse(help.explanation.isEmpty, "\(help.rawValue) needs an explanation")
            XCTAssertGreaterThan(
                help.explanation.count, 120,
                "\(help.rawValue)'s explanation should be the paragraph that used to be printed, not a stub"
            )
        }
    }

    func testTheIdentifiersAreStableAndDistinct() {
        // The UI suite asserts on these, and ticket 19's hardware verification
        // recorded `connect.transport.usb.…`; renaming one is a deliberate change
        // with a test to update, not an accident.
        XCTAssertEqual(TransportHelp.bluetooth.helpIdentifier, "connect.transport.ble.help")
        XCTAssertEqual(TransportHelp.serial.helpIdentifier, "connect.transport.usb.help")
        XCTAssertEqual(TransportHelp.bluetooth.copyIdentifier, "connect.transport.ble.copy")
        XCTAssertEqual(TransportHelp.serial.copyIdentifier, "connect.transport.usb.copy")

        let identifiers = TransportHelp.allCases.flatMap { [$0.helpIdentifier, $0.copyIdentifier] }
        XCTAssertEqual(Set(identifiers).count, identifiers.count, "two elements must not share one identifier")
    }

    func testTheExplanationKeepsTheFactsTheSectionUsedToState() {
        // Bluetooth: the scan is filtered on the Studio service, already-connected
        // keyboards are asked for as well, and pairing is a prerequisite.
        let bluetooth = TransportHelp.bluetooth.explanation
        XCTAssertTrue(bluetooth.contains("ZMK Studio"), "the BLE explanation must name the service it scans for")
        XCTAssertTrue(bluetooth.contains("System Settings"), "the BLE explanation must say where to pair the keyboard")
        XCTAssertTrue(
            bluetooth.contains("encrypted"),
            "the BLE explanation must say the link is encrypted, which is why pairing comes first"
        )
        XCTAssertTrue(
            bluetooth.contains("already connected"),
            "the BLE explanation must say it also asks macOS about keyboards that are already connected"
        )

        // USB: the ports are CDC-ACM, nothing filters them, and the list refreshes
        // itself.
        let serial = TransportHelp.serial.explanation
        XCTAssertTrue(serial.contains("CDC-ACM"), "the USB explanation must name what it lists")
        XCTAssertTrue(
            serial.contains("nothing to filter on"),
            "the USB explanation must say why it cannot pick the keyboard for you"
        )
        XCTAssertTrue(
            serial.contains("refreshes"),
            "the USB explanation must say the list keeps itself current"
        )

        XCTAssertNotEqual(bluetooth, serial, "the two transports are explained differently, not with one paragraph")
    }

    func testTheEmptyStateSentencesStayOnScreenRatherThanBehindTheQuestionMark() {
        // These are the sentences the section prints when it has nothing to list,
        // and they are the state explaining itself: a first run must not need a
        // click to learn that nothing was found. Pinned literally because the UI
        // suite pins the same two strings on screen.
        let onScreen = [
            "No keyboards listed yet. Press Scan; the keyboard must be switched on and paired with this Mac.",
            "No serial devices found. Plug the keyboard in with a USB data cable; macOS names the port after the keyboard."
        ]

        for help in TransportHelp.allCases {
            for sentence in onScreen {
                XCTAssertFalse(
                    help.explanation.contains(sentence),
                    "\(help.rawValue)'s explanation must not swallow the empty-state sentence: it belongs on screen"
                )
            }
        }

        // The pill answers too, and a pill is not copy: this asserts the
        // explanations did not absorb the status vocabulary they replace.
        XCTAssertFalse(TransportHelp.bluetooth.explanation.contains("Not scanning"))
        XCTAssertFalse(TransportHelp.serial.explanation.contains("No ports"))
    }

    func testTheControlIsNamedForVoiceOverRatherThanForItsGlyph() {
        XCTAssertEqual(TransportHelp.bluetooth.helpLabel, "How Bluetooth LE works")
        XCTAssertEqual(TransportHelp.serial.helpLabel, "How USB serial works")

        for help in TransportHelp.allCases {
            XCTAssertFalse(
                help.helpLabel.contains("?"),
                "the accessibility label must not be the glyph a mouse user sees"
            )
            XCTAssertTrue(
                help.helpLabel.contains(help.title),
                "\(help.rawValue)'s label must name its own section, so three controls in one screen stay distinguishable"
            )
            XCTAssertFalse(help.helpTip.isEmpty, "the hover tooltip must say something")
            XCTAssertTrue(
                help.helpTip.contains(help.title),
                "\(help.rawValue)'s tooltip must name its own section too"
            )
        }

        XCTAssertNotEqual(
            TransportHelp.bluetooth.helpLabel,
            TransportHelp.serial.helpLabel,
            "two identical labels would make the two controls indistinguishable to VoiceOver"
        )
    }

    func testTheSectionIdentifierMatchesTheAccessibilityIdentifiers() {
        // `sectionID` is the one spelling behind four identifiers; this is what
        // stops `ble`/`usb` drifting into `bluetooth`/`serial` in one half of the
        // file and not the other.
        for help in TransportHelp.allCases {
            XCTAssertTrue(
                help.helpIdentifier.hasSuffix("connect.transport.\(help.sectionID).help"),
                "\(help.rawValue)'s button identifier must be built from its section id"
            )
            XCTAssertTrue(
                help.copyIdentifier.hasSuffix("connect.transport.\(help.sectionID).copy"),
                "\(help.rawValue)'s explanation identifier must be built from its section id"
            )
        }
    }
}
