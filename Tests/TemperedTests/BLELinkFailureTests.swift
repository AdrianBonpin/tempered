import XCTest
@testable import Tempered

/// The failure vocabulary: what the radio's state means, which failures need a
/// pairing rather than a retry, and what the app offers afterwards.
///
/// Acceptance criterion 4 is "a link drop surfaces as a visible error with
/// reconnect offered; the app never hangs". The "never hangs" half is the
/// deadline the RPC client already owns and these terminal states; the "reconnect
/// offered" half is `BLEReconnectPolicy`, and this is where it is proven.
final class BLELinkFailureTests: XCTestCase {
    // MARK: - Radio availability

    func testOnlyAReadyRadioMayScan() {
        XCTAssertTrue(BLEAvailability.ready.canScan)
        for state: BLEAvailability in [.unknown, .poweredOff, .unauthorized, .unsupported, .resetting] {
            XCTAssertFalse(state.canScan, "\(state) must not offer a scan it cannot run")
        }
        XCTAssertNil(BLEAvailability.ready.issue, "a working radio says nothing")
    }

    func testEveryUnavailableRadioSaysWhatToDoAboutIt() {
        for state: BLEAvailability in [.unknown, .poweredOff, .unauthorized, .unsupported, .resetting] {
            let issue = state.issue
            XCTAssertNotNil(issue, "\(state) needs copy, or the section is silent about a dead radio")
            XCTAssertFalse(issue?.isEmpty ?? true)
        }
        // The two the user can act on name the action.
        XCTAssertTrue(BLEAvailability.poweredOff.issue?.contains("Turn it on") ?? false)
        XCTAssertTrue(BLEAvailability.unauthorized.issue?.contains("System Settings") ?? false)
        XCTAssertTrue(BLEAvailability.unsupported.issue?.contains("no Bluetooth LE radio") ?? false)
    }

    // MARK: - Mapping a refusal to a typed error

    func testAnAttEncryptionRefusalIsAPairingProblemNotARetry() {
        // The Studio characteristic requires encryption, so this is how a plain
        // link is refused. Retrying produces the same refusal; pairing fixes it.
        for code: BLEFailureCode in [.insufficientAuthentication, .insufficientEncryption, .insufficientKeySize] {
            XCTAssertEqual(
                BLEFailureMapping.writeError(name: "RanTemper", code: code),
                .encryptionRequired(name: "RanTemper"),
                "\(code) means the link is not encrypted enough"
            )
            XCTAssertEqual(
                BLEFailureMapping.connectError(name: "RanTemper", code: code),
                .encryptionRequired(name: "RanTemper")
            )
            XCTAssertEqual(
                BLEFailureMapping.lossError(name: "RanTemper", code: code),
                .encryptionRequired(name: "RanTemper")
            )
        }
    }

    func testAWriteOnADeadLinkIsALinkLoss() {
        for code: BLEFailureCode in [.notConnected, .peerDisconnected, .connectionFailed, .connectionTimeout] {
            XCTAssertEqual(
                BLEFailureMapping.writeError(name: "RanTemper", code: code),
                .linkLost(name: "RanTemper")
            )
        }
    }

    func testAWriteRefusedForAnotherReasonKeepsItsCode() {
        XCTAssertEqual(
            BLEFailureMapping.writeError(name: "RanTemper", code: .other),
            .writeRefused(name: "RanTemper", code: .other)
        )
        XCTAssertEqual(
            BLEFailureMapping.writeError(name: "RanTemper", code: .cancelled),
            .writeRefused(name: "RanTemper", code: .cancelled)
        )
    }

    func testAConnectThatTimesOutIsAKeyboardThatDidNotAnswer() {
        for code: BLEFailureCode in [.connectionTimeout, .connectionFailed, .notConnected, .peerDisconnected] {
            XCTAssertEqual(
                BLEFailureMapping.connectError(name: "RanTemper", code: code),
                .keyboardUnreachable(name: "RanTemper")
            )
        }
        XCTAssertEqual(
            BLEFailureMapping.connectError(name: "RanTemper", code: .other),
            .connectFailed(name: "RanTemper", code: .other)
        )
    }

    func testEveryFailureCodeMapsToExactlyOneErrorSoNoneIsSwallowedAsSuccess() {
        let codes: [BLEFailureCode] = [
            .notConnected, .connectionTimeout, .peerDisconnected, .connectionFailed,
            .cancelled, .insufficientAuthentication, .insufficientEncryption,
            .insufficientKeySize, .other,
        ]
        for code in codes {
            // Nothing here returns "no error"; every path is a typed failure.
            XCTAssertNotNil(BLEFailureMapping.writeError(name: "K", code: code).keyboardName)
            switch BLEFailureMapping.connectError(name: "K", code: code) {
            case .connectFailed, .keyboardUnreachable, .encryptionRequired:
                break
            default:
                XCTFail("a connect refusal must stay a connect failure for \(code)")
            }
            switch BLEFailureMapping.lossError(name: "K", code: code) {
            case .linkLost, .encryptionRequired:
                break
            default:
                XCTFail("a lost link must stay a lost link for \(code)")
            }
        }
    }

    // MARK: - What is offered afterwards

    func testALostLinkOffersAReconnectByName() {
        XCTAssertEqual(
            BLEReconnectPolicy.offer(after: .linkLost(name: "RanTemper")),
            .reconnect(name: "RanTemper")
        )
        XCTAssertEqual(
            BLEReconnectPolicy.offer(after: .keyboardUnreachable(name: "RanTemper")),
            .reconnect(name: "RanTemper"),
            "a keyboard that went to sleep is worth one more try"
        )
        XCTAssertEqual(
            BLEReconnectPolicy.offer(after: .connectFailed(name: "RanTemper", code: .other)),
            .reconnect(name: "RanTemper")
        )
    }

    func testAnEncryptionRefusalOffersPairingRatherThanAReconnect() {
        XCTAssertEqual(
            BLEReconnectPolicy.offer(after: .encryptionRequired(name: "RanTemper")),
            .pairFirst(name: "RanTemper")
        )
    }

    func testADeadRadioOffersTheRadioToBeFixed() {
        XCTAssertEqual(
            BLEReconnectPolicy.offer(after: .radioUnavailable(.poweredOff)),
            .fixRadio(.poweredOff)
        )
        XCTAssertEqual(
            BLEReconnectPolicy.offer(after: .radioUnavailable(.unauthorized)),
            .fixRadio(.unauthorized)
        )
    }

    func testAKeyboardThatCannotSpeakStudioIsNotOfferedASecondTry() {
        // There is nothing to retry: the keyboard answered, and it is not serving
        // Studio on this link.
        let missing = BLELinkError.characteristicMissing(name: "Lucky65")
        XCTAssertEqual(BLEReconnectPolicy.offer(after: missing), .nothingToOffer(missing))

        let refused = BLELinkError.writeRefused(name: "RanTemper", code: .other)
        XCTAssertEqual(BLEReconnectPolicy.offer(after: refused), .nothingToOffer(refused))
    }

    func testEveryFailureHasSomeTerminalOfferSoNothingSpins() {
        let failures: [BLELinkError] = [
            .radioUnavailable(.poweredOff),
            .keyboardUnreachable(name: "K"),
            .characteristicMissing(name: "K"),
            .encryptionRequired(name: "K"),
            .linkLost(name: "K"),
            .writeRefused(name: "K", code: .other),
            .connectFailed(name: "K", code: .other),
        ]
        for failure in failures {
            switch BLEReconnectPolicy.offer(after: failure) {
            case .reconnect(let name), .pairFirst(let name):
                XCTAssertFalse(name.isEmpty, "an offer must name the keyboard it is about")
            case .fixRadio(let availability):
                XCTAssertNotNil(availability.issue)
            case .nothingToOffer(let error):
                // Still a state with copy: `EditorSession.describeBLE` answers for
                // every case, so "nothing to offer" is never a blank screen.
                XCTAssertFalse(EditorSession.describeBLE(error).isEmpty)
            }
        }
    }

    // MARK: - The copy a person reads

    func testEveryLinkFailureIsExplainedInTermsOfWhatToDo() {
        let expected: [(BLELinkError, String)] = [
            (.radioUnavailable(.poweredOff), "Turn it on"),
            (.keyboardUnreachable(name: "RanTemper"), "switched on"),
            (.characteristicMissing(name: "RanTemper"), "ZMK Studio"),
            (.encryptionRequired(name: "RanTemper"), "System Settings"),
            (.linkLost(name: "RanTemper"), "lost"),
            (.writeRefused(name: "RanTemper", code: .other), "refused a request"),
            (.connectFailed(name: "RanTemper", code: .other), "refused the connection"),
        ]
        for (error, phrase) in expected {
            let copy = EditorSession.describeBLE(error)
            XCTAssertTrue(
                copy.contains(phrase),
                "\(error) should mention '\(phrase)', got: \(copy)"
            )
        }
    }

    func testALinkFailureReachesTheUserThroughTheSessionCopy() {
        // `describe` is what the session puts on the connect screen after any
        // failed start, so a BLE failure must not fall through to the generic
        // sentence.
        XCTAssertTrue(EditorSession.describe(BLELinkError.linkLost(name: "RanTemper")).contains("lost"))
        XCTAssertNotEqual(
            EditorSession.describe(BLELinkError.linkLost(name: "RanTemper")),
            "The session could not start. Try again."
        )
    }

    func testAFailureNamesItsKeyboard() {
        XCTAssertEqual(BLELinkError.linkLost(name: "RanTemper").keyboardName, "RanTemper")
        XCTAssertEqual(BLELinkError.encryptionRequired(name: "K").keyboardName, "K")
        XCTAssertNil(BLELinkError.radioUnavailable(.poweredOff).keyboardName)
        XCTAssertNil(BLELinkError.characteristicMissing(name: "K").keyboardName)
    }
}
