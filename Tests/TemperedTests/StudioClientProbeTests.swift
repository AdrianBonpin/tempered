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
        // A keyboard that failed the request and did not say more — busy, wedged,
        // or an error this client has no case for. That is not "unsupported",
        // and not "locked": it is a failure to report.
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

    // MARK: - A locked keyboard defers the probe
    //
    // Every keymap and combos handler is `ZMK_STUDIO_RPC_HANDLER_SECURED` in the
    // firmware, so a locked keyboard answers `UNLOCK_REQUIRED` to both probes
    // before their handlers run. That is not "unsupported" and not a transient
    // failure: it is "ask me later", and the client must survive it — a connect
    // that threw here could never reach a freshly booted Temper.

    func testAProbeRefusedWithUnlockRequiredIsDeferredNotUnsupported() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        let probe = Task { try await client.probeCapabilities() }
        try await refuseBothProbes(over: transport)

        let probed = try await probe.value
        XCTAssertEqual(probed.combos, .unprobed, "a locked keyboard proved nothing about combos")
        XCTAssertEqual(probed.customBehaviors, .unprobed)
        XCTAssertFalse(probed.supports(.combos), "unprobed is still not supported")
        XCTAssertTrue(probed.awaitsUnlock)
        XCTAssertEqual(probed.deferredUntilUnlock, [.combos, .customBehaviors])

        // The refusal was also the freshest lock-state evidence, so the session
        // now knows the floor it is standing on.
        let lockState = await client.currentLockState()
        XCTAssertEqual(lockState, .locked)
        let remembered = await client.probedCapabilities()
        XCTAssertEqual(remembered, probed, "the deferral is remembered, not just returned")
    }

    func testReProbingAsksOnlyForTheCapabilitiesTheLockDeferred() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        let probe = Task { try await client.probeCapabilities() }

        // Combos is deferred; custom behaviours is a definitive "not here".
        await transport.waitForWrites(1)
        let firstID = await transport.requestID(at: 0)
        try await transport.send(.metaError(requestID: try XCTUnwrap(firstID), condition: .unlockRequired))
        await transport.waitForWrites(2)
        let secondID = await transport.requestID(at: 1)
        try await transport.send(.metaError(requestID: try XCTUnwrap(secondID), condition: .rpcNotFound))

        let probed = try await probe.value
        XCTAssertEqual(probed.combos, .unprobed)
        XCTAssertEqual(probed.customBehaviors, .unsupported)
        XCTAssertEqual(probed.deferredUntilUnlock, [.combos], "only combos is waiting for the unlock")

        // The keyboard is unlocked; settle what the lock deferred.
        let settling = Task { try await client.probeDeferredCapabilities() }
        await transport.waitForWrites(3)
        let thirdID = await transport.requestID(at: 2)
        try await transport.send(.combos(requestID: try XCTUnwrap(thirdID), maxCombos: 8))

        let settled = try await settling.value
        XCTAssertEqual(settled.combos, .supported)
        XCTAssertEqual(settled.customBehaviors, .unsupported, "a settled verdict is not asked again")
        XCTAssertFalse(settled.awaitsUnlock)
        XCTAssertEqual(settled.deferredUntilUnlock, [])

        // Three requests, not four: the unsupported capability was not re-probed.
        let requests = await transport.requests
        XCTAssertEqual(requests.count, 3)
        guard case .combos(let combos) = requests[2].subsystem else {
            return XCTFail("the re-probe must be combos.get_combos, got \(String(describing: requests[2].subsystem))")
        }
        XCTAssertEqual(combos.requestType, .getCombos(true))
    }

    func testReProbingAStillLockedKeyboardKeepsTheCapabilityDeferred() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        let probe = Task { try await client.probeCapabilities() }
        try await refuseBothProbes(over: transport)
        let deferred = try await probe.value
        XCTAssertTrue(deferred.awaitsUnlock)

        // The user has not done the gesture yet: the answer is the same refusal.
        let settling = Task { try await client.probeDeferredCapabilities() }
        await transport.waitForWrites(3)
        let firstID = await transport.requestID(at: 2)
        try await transport.send(.metaError(requestID: try XCTUnwrap(firstID), condition: .unlockRequired))
        await transport.waitForWrites(4)
        let secondID = await transport.requestID(at: 3)
        try await transport.send(.metaError(requestID: try XCTUnwrap(secondID), condition: .unlockRequired))

        let settled = try await settling.value
        XCTAssertEqual(settled.combos, .unprobed)
        XCTAssertEqual(settled.customBehaviors, .unprobed)
        XCTAssertTrue(settled.awaitsUnlock, "still locked still means still deferred")
        XCTAssertEqual(settled.deferredUntilUnlock, [.combos, .customBehaviors])
    }

    func testAFullRoundAlsoSettlesWhatALockedRoundDeferred() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        let firstRound = Task { try await client.probeCapabilities() }
        try await refuseBothProbes(over: transport)
        let deferred = try await firstRound.value
        XCTAssertTrue(deferred.awaitsUnlock)

        // A full round is idempotent, so an app that just re-runs the probe after
        // the unlock gets the same answer `probeDeferredCapabilities()` would.
        let secondRound = Task { try await client.probeCapabilities() }
        await transport.waitForWrites(3)
        let firstID = await transport.requestID(at: 2)
        try await transport.send(.combos(requestID: try XCTUnwrap(firstID), maxCombos: 8))
        await transport.waitForWrites(4)
        let secondID = await transport.requestID(at: 3)
        try await transport.send(
            .customBehaviors(requestID: try XCTUnwrap(secondID), behaviors: [], max: 12)
        )

        let settled = try await secondRound.value
        XCTAssertEqual(settled.combos, .supported)
        XCTAssertEqual(settled.customBehaviors, .supported)
        XCTAssertFalse(settled.awaitsUnlock, "a settled capability leaves no deferral behind")
    }

    // MARK: - Helpers

    /// Answers both probes of a fresh round with `UNLOCK_REQUIRED`, exactly as a
    /// locked keyboard does.
    private func refuseBothProbes(over transport: ScriptedTransport) async throws {
        await transport.waitForWrites(1)
        let firstID = await transport.requestID(at: 0)
        try await transport.send(.metaError(requestID: try XCTUnwrap(firstID), condition: .unlockRequired))
        await transport.waitForWrites(2)
        let secondID = await transport.requestID(at: 1)
        try await transport.send(.metaError(requestID: try XCTUnwrap(secondID), condition: .unlockRequired))
    }
}
