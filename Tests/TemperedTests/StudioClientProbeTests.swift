import XCTest
@testable import Tempered

/// Proves the connect-time Capability Probe (ADR 0002): support is what the
/// keyboard just demonstrated, and `RPC_NOT_FOUND` — not a version number — is
/// how "unsupported" is spelled.
final class StudioClientProbeTests: XCTestCase {
    func testForkOnlyProbesAreUnsupportedWhenTheKeyboardAnswersRPCNotFound() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        let probe = Task { try await client.probeCapabilities() }

        // First probe: combos.
        await transport.waitForWrites(1)
        let firstSentID = await transport.requestID(at: 0)
        try await transport.send(
            .metaError(requestID: try XCTUnwrap(firstSentID), condition: .rpcNotFound)
        )

        // Second probe: custom behaviours.
        await transport.waitForWrites(2)
        let secondSentID = await transport.requestID(at: 1)
        try await transport.send(
            .metaError(requestID: try XCTUnwrap(secondSentID), condition: .rpcNotFound)
        )

        let probed = try await probe.value
        XCTAssertEqual(probed.combos, .unsupported)
        XCTAssertEqual(probed.customBehaviors, .unsupported)
        XCTAssertFalse(probed.supports(.combos))
        XCTAssertFalse(probed.supports(.customBehaviors))
    }

    func testForkOnlyProbesAreSupportedWhenTheKeyboardAnswersThem() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        let probe = Task { try await client.probeCapabilities() }

        await transport.waitForWrites(1)
        let firstSentID = await transport.requestID(at: 0)
        try await transport.send(.combos(requestID: try XCTUnwrap(firstSentID), maxCombos: 8))

        await transport.waitForWrites(2)
        let secondSentID = await transport.requestID(at: 1)
        try await transport.send(
            .customBehaviors(
                requestID: try XCTUnwrap(secondSentID),
                behaviors: [
                    .with {
                        $0.kind = "hold-tap"
                        $0.displayName = "Home row hold-tap"
                    }
                ],
                max: 4
            )
        )

        let probed = try await probe.value
        XCTAssertEqual(probed.combos, .supported)
        XCTAssertEqual(probed.customBehaviors, .supported)
        XCTAssertTrue(probed.supports(.combos))
        XCTAssertTrue(probed.supports(.customBehaviors))

        // The set is remembered, so later routes can ask without probing again.
        let remembered = await client.probedCapabilities()
        XCTAssertEqual(remembered, probed)
    }

    func testProbingAsksOnlyForForkOnlySurface() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        let probe = Task { try await client.probeCapabilities() }

        await transport.waitForWrites(1)
        let firstSentID = await transport.requestID(at: 0)
        try await transport.send(.metaError(requestID: try XCTUnwrap(firstSentID), condition: .rpcNotFound))
        await transport.waitForWrites(2)
        let secondSentID = await transport.requestID(at: 1)
        try await transport.send(.metaError(requestID: try XCTUnwrap(secondSentID), condition: .rpcNotFound))
        _ = try await probe.value

        // Exactly two requests, both reads of fork-only surface. Nothing asks
        // the keyboard for a version: the protocol has no such message, and the
        // client must not pretend otherwise.
        let requests = await transport.requests
        XCTAssertEqual(requests.count, 2)
        guard case .combos(let combos) = requests[0].subsystem else {
            return XCTFail("the first probe must be combos.get_combos, got \(String(describing: requests[0].subsystem))")
        }
        XCTAssertEqual(combos.requestType, .getCombos(true))
        guard case .behaviors(let behaviors) = requests[1].subsystem else {
            return XCTFail("the second probe must be behaviors.get_custom_behaviors, got \(String(describing: requests[1].subsystem))")
        }
        XCTAssertEqual(behaviors.requestType, .getCustomBehaviors(true))
    }

    func testCapabilitiesAreUnprobedUntilTheProbeRuns() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        let before = await client.probedCapabilities()
        XCTAssertNil(before)

        let unprobed = ProbedCapabilities()
        XCTAssertEqual(unprobed.combos, .unprobed)
        XCTAssertEqual(unprobed.customBehaviors, .unprobed)
        XCTAssertFalse(unprobed.supports(.combos), "an unprobed capability is not a licence to offer the route")
    }

    func testAProbeFailureThatIsNotRPCNotFoundIsNotSilentlyTreatedAsUnsupported() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        let probe = Task { try await client.probeCapabilities() }
        await transport.waitForWrites(1)
        let sentID = await transport.requestID(at: 0)
        // The keyboard is locked, not missing the subsystem: that is not
        // "unsupported", it is a failure to report.
        try await transport.send(.metaError(requestID: try XCTUnwrap(sentID), condition: .generic))

        do {
            _ = try await probe.value
            XCTFail("a non-RPC_NOT_FOUND probe failure must propagate")
        } catch {
            XCTAssertEqual(error as? StudioError, .generic)
        }

        let remembered = await client.probedCapabilities()
        XCTAssertNil(remembered, "a failed probe must not record a capability set")
    }
}
