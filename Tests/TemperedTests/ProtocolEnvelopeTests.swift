import SwiftProtobuf
import XCTest
@testable import Tempered

/// Pins the committed protocol messages the rest of the client is built on.
///
/// These tests fail if regeneration loses a subsystem — the fork's `combos` and
/// custom-behaviour extensions included — or if the SwiftProtobuf runtime drifts
/// away from the version the messages were generated with. Wire bytes are
/// hand-derived from the proto field numbers, not read back from the generated
/// code, so a codegen change that silently renumbered a field would show up here.
final class ProtocolEnvelopeTests: XCTestCase {
    func testRequestEnvelopeCarriesARequestIDAndOneSubsystemCase() throws {
        let request = Zmk_Studio_Request.with {
            $0.requestID = 42
            $0.combos = .with { $0.getCombos = true }
        }

        XCTAssertEqual(request.subsystem, .combos(.with { $0.getCombos = true }))

        let decoded = try Zmk_Studio_Request(serializedBytes: request.serializedData())

        XCTAssertEqual(decoded.requestID, 42)
        XCTAssertEqual(decoded, request)
        XCTAssertEqual(try decoded.serializedData(), try request.serializedData())
    }

    func testRequestEnvelopeWireBytes() throws {
        // Field 1 (`request_id`, varint) = 42; field 6 (`combos`, length
        // delimited) holding field 1 (`get_combos`, varint) = true.
        let request = Zmk_Studio_Request.with {
            $0.requestID = 42
            $0.combos = .with { $0.getCombos = true }
        }

        XCTAssertEqual(
            try Array(request.serializedData()),
            [0x08, 0x2A, 0x32, 0x02, 0x08, 0x01]
        )
    }

    func testEverySubsystemCaseIsConstructibleOnARequest() {
        // Enumerated by hand against studio.proto: dropping any of these from
        // the generated types means a route has no way to reach the firmware.
        let requests: [Zmk_Studio_Request] = [
            .with { $0.core = .with { $0.getLockState = true } },
            .with { $0.behaviors = .with { $0.listAllBehaviors = true } },
            .with { $0.behaviors = .with { $0.getCustomBehaviors = true } },
            .with { $0.keymap = .with { $0.getKeymap = true } },
            .with { $0.combos = .with { $0.getCombos = true } },
        ]

        XCTAssertEqual(requests.count, 5)
        for request in requests {
            XCTAssertNotNil(request.subsystem)
        }
    }

    func testErrorResponseEnvelopeIsConstructible() throws {
        // RPC_NOT_FOUND is the capability-probe signal (ADR 0002); the response
        // envelope has to be able to carry the request's ID and that error.
        let response = Zmk_Studio_Response.with {
            $0.requestResponse = .with {
                $0.requestID = 42
                $0.meta = .with { $0.simpleError = .rpcNotFound }
            }
        }

        let decoded = try Zmk_Studio_Response(serializedBytes: response.serializedData())

        XCTAssertEqual(decoded, response)
        guard case .requestResponse(let requestResponse) = decoded.type else {
            return XCTFail("expected a request_response envelope, got \(String(describing: decoded.type))")
        }
        XCTAssertEqual(requestResponse.requestID, 42)
        guard case .meta(let meta) = requestResponse.subsystem,
              case .simpleError(let error) = meta.responseType
        else {
            return XCTFail("expected a meta simple_error, got \(String(describing: requestResponse.subsystem))")
        }
        XCTAssertEqual(error, .rpcNotFound)
    }

    func testNotificationEnvelopeIsConstructible() throws {
        // Unsolicited notifications arrive mid-conversation on the same
        // transport, so they share the response envelope's oneof.
        let notification = Zmk_Studio_Response.with {
            $0.notification = .with {
                $0.core = .with { $0.lockStateChanged = .zmkStudioCoreLockStateUnlocked }
            }
        }

        let decoded = try Zmk_Studio_Response(serializedBytes: notification.serializedData())

        XCTAssertEqual(decoded, notification)
        guard case .notification(let payload) = decoded.type,
              case .core(let core) = payload.subsystem,
              case .lockStateChanged(let lockState) = core.notificationType
        else {
            return XCTFail("expected a core lock_state_changed notification")
        }
        XCTAssertEqual(lockState, .zmkStudioCoreLockStateUnlocked)
    }

    func testSwiftProtobufRuntimeMatchesTheGeneratingPlugin() {
        // project.yml pins the runtime to the version scripts/proto-codegen.sh
        // generates with. Bumping one without the other is a wire-compatibility
        // question, so make the drift loud.
        XCTAssertEqual(
            SwiftProtobuf.Version.versionString,
            "1.41.0",
            "regenerate Sources/Tempered/Protocol/Generated with scripts/proto-codegen.sh if this moved"
        )
    }
}
