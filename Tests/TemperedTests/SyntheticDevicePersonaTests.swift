import XCTest
@testable import Tempered

/// Proves the two scriptable personas (spec seam 3): a **locked** keyboard
/// refuses writes until its `studio_unlock` gesture is done, and a
/// **stock-upstream** keyboard answers the fork-only surface with
/// `RPC_NOT_FOUND`, which is the only "unsupported" the protocol has (ADR 0002).
final class SyntheticDevicePersonaTests: XCTestCase {
    // MARK: - Locked

    func testTheLockedPersonaRefusesAWriteAndNoFrameIsWritten() async throws {
        let harness = SyntheticDeviceHarness(persona: .lockedTemper)
        let lockState = try await harness.client.getLockState()
        XCTAssertEqual(lockState, .locked)

        do {
            _ = try await harness.client.setLayerBinding(
                layerID: 0,
                keyPosition: 30,
                binding: TemperBinding.kp(.escape).proto
            )
            XCTFail("a locked keyboard must refuse a write")
        } catch {
            XCTAssertEqual(error as? StudioError, .unlockRequired)
        }

        // Refused before a frame existed, so the keyboard only ever saw the lock
        // question: the gate is the client's, and it fails closed.
        let log = await harness.session.device.requestLog
        XCTAssertEqual(log.count, 1)
        XCTAssertFalse(log.contains { SyntheticDeviceState.isWrite($0) })
    }

    func testTheDeviceItselfRefusesWritesWhileLocked() async throws {
        // The keyboard's own gate, asked directly: the client's local refusal
        // would otherwise answer first and hide whether the peer enforces
        // anything at all.
        let harness = SyntheticDeviceHarness(persona: .lockedTemper)
        let request = Zmk_Studio_Request.with {
            $0.requestID = 7
            $0.keymap = .with {
                $0.setLayerBinding = .with {
                    $0.layerID = 0
                    $0.keyPosition = 0
                    $0.binding = TemperBinding.kp(.escape).proto
                }
            }
        }

        let responses = await harness.send(request)
        XCTAssertEqual(responses, [StudioReply.error(.unlockRequired, requestID: 7)])

        // And nothing changed: a refusal is a refusal, not a silent write.
        let keymap = await harness.session.device.keymap
        XCTAssertEqual(keymap.layers[0].bindings[0], TemperBinding.kp(.q).proto)
    }

    func testTheScriptedUnlockGestureReachesTheClientAndUnblocksTheWrite() async throws {
        let harness = SyntheticDeviceHarness(persona: .lockedTemper)
        let lockState = try await harness.client.getLockState()
        XCTAssertEqual(lockState, .locked)

        // Subscribe first: the client seeds a late subscriber with the state it
        // already knows, and buffers everything after it.
        let updates = await harness.lockStateUpdates()
        let seeded = await nextElement(from: updates, awaited: "the seeded lock state")
        XCTAssertEqual(seeded, .locked)

        // The user pressed `studio_unlock` on the keyboard.
        await harness.session.simulateUnlockGesture()

        let announced = await nextElement(
            from: updates,
            awaited: "lock_state_changed announcement for the unlock gesture"
        )
        XCTAssertEqual(announced, .unlocked, "the change arrives as core.lock_state_changed")

        // The same write that was refused above now goes through, over the wire.
        let edit = TemperBinding.kp(.escape).proto
        let result = try await harness.client.setLayerBinding(
            layerID: 0,
            keyPosition: 30,
            binding: edit
        )
        XCTAssertEqual(result, .setLayerBindingRespOk)

        let reloaded = try await harness.client.getKeymap()
        XCTAssertEqual(reloaded.layers[0].bindings[30], edit)
    }

    // MARK: - Builders

    /// A combo the device accepts, for the tests that need one on the wire.
    private func validCombo() -> Zmk_Combos_Combo {
        .with {
            $0.keyPositions = [0, 1]
            $0.binding = TemperBinding.kp(.escape).proto
        }
    }

    func testTheUnlockGestureIsAlsoAPublishedNotification() async throws {
        let harness = SyntheticDeviceHarness(persona: .lockedTemper)
        let notifications = await harness.notifications()

        // No client request first, on purpose: this is the flow where the device
        // acts while nothing has made its serve loop busy — the gesture can beat
        // the loop, and the announcement must survive that.
        await harness.session.simulateUnlockGesture()

        let first = await nextElement(from: notifications, awaited: "unlock notification")
        XCTAssertEqual(first, .lockStateChanged(.unlocked))
    }

    func testAnAnnouncementMadeBeforeTheServeLoopIsPumpingIsNeverLost() async throws {
        // The window is real: `SyntheticDeviceSession.init` starts `serve` in an
        // unstructured task, so a gesture fired immediately after construction
        // can arrive before the loop has run at all. The device was once
        // `guard let outbound else { return }` in that state, which silently
        // dropped the notification; because a lost notification and a pending one
        // look the same, that showed up as a hung test rather than a red one.
        //
        // Each iteration constructs a fresh session — a fresh window — and fires
        // the gesture with no intervening request whatsoever.
        for iteration in 0..<25 {
            let harness = SyntheticDeviceHarness(persona: .lockedTemper)
            let notifications = await harness.notifications()

            await harness.session.simulateUnlockGesture()

            let announced = await nextElement(
                from: notifications,
                awaited: "unlock notification on iteration \(iteration)"
            )
            XCTAssertEqual(
                announced,
                .lockStateChanged(.unlocked),
                "iteration \(iteration): the device announced the unlock before its serve loop was pumping"
            )
        }
    }

    func testAnAnnouncementOnAClosedLinkIsCountedRatherThanSilentlyDropped() async throws {
        let harness = SyntheticDeviceHarness(persona: .lockedTemper)

        // Answering a request is what proves the serve loop has a wire. Without
        // it the device could still be waiting for one, and an announcement made
        // then is queued for the flush rather than lost — which is the right
        // behaviour, and not what this test is about.
        let lockState = try await harness.client.getLockState()
        XCTAssertEqual(lockState, .locked)
        let notifications = await harness.notifications()

        harness.session.disconnect()

        // The gesture still happens — the keyboard is a keyboard — but there is
        // no wire left to announce it on.
        await harness.session.simulateUnlockGesture()

        let undelivered = await harness.session.device.undeliveredResponses
        XCTAssertEqual(
            undelivered,
            1,
            "a notification that could not be delivered is counted, so the loss has a name"
        )

        // And a client waiting for it is told the stream is over rather than left
        // parked: "the link is gone" is a different answer from "still waiting",
        // and the difference is what keeps a mistake from hanging a suite.
        let outcome = await notifications.next()
        XCTAssertEqual(outcome, .finished, "a closed link ends the stream, so no waiter parks forever")
    }

    func testTheClientCanLockTheKeyboardAndIsRefusedAgain() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let updates = await harness.client.lockStateUpdates()
        var lockStates = updates.makeAsyncIterator()
        let seeded = await lockStates.next()
        XCTAssertEqual(seeded, .unlocked)

        let reply = try await harness.client.request(
            .with { $0.core = .with { $0.lock = true } }
        )
        // `core.lock` has no response message in the proto, because locking is a
        // state change rather than a value: the acknowledgement is `no_response`
        // and the change travels as a notification.
        guard case .meta(let meta) = reply.subsystem, case .noResponse = meta.responseType else {
            return XCTFail("core.lock is acknowledged with no_response, got \(reply)")
        }

        let announced = await lockStates.next()
        XCTAssertEqual(announced, .locked)

        do {
            _ = try await harness.client.setLayerBinding(
                layerID: 0,
                keyPosition: 0,
                binding: TemperBinding.kp(.escape).proto
            )
            XCTFail("a keyboard that has just been locked must refuse writes")
        } catch {
            XCTAssertEqual(error as? StudioError, .unlockRequired)
        }
    }

    // MARK: - Stock upstream

    func testTheStockPersonaAnswersForkOnlyProbesWithRPCNotFound() async throws {
        let harness = SyntheticDeviceHarness(persona: .stockUpstream)

        let probed = try await harness.client.probeCapabilities()
        XCTAssertEqual(probed.combos, .unsupported)
        XCTAssertEqual(probed.customBehaviors, .unsupported)
        XCTAssertFalse(probed.supports(.combos), "no combos route on a stock keyboard")
        XCTAssertFalse(probed.supports(.customBehaviors))

        // A direct ask is refused with the same typed error, not with silence.
        do {
            _ = try await harness.client.request(.with { $0.combos = .with { $0.getCombos = true } })
            XCTFail("a stock keyboard has no combos subsystem")
        } catch {
            XCTAssertEqual(error as? StudioError, .rpcNotFound)
        }
    }

    func testTheStockPersonaStillServesTheUpstreamSurface() async throws {
        let harness = SyntheticDeviceHarness(persona: .stockUpstream)

        let info = try await harness.client.getDeviceInfo()
        XCTAssertEqual(info.name, "RanTemper")
        let keymap = try await harness.client.getKeymap()
        XCTAssertEqual(keymap.layers.count, 7)
        let ids = try await harness.client.listAllBehaviors()
        XCTAssertEqual(ids, TemperProfile.behaviours.map(\.localID))
        let layouts = try await harness.client.getPhysicalLayouts()
        XCTAssertEqual(layouts.layouts, [TemperLayout.physicalLayout])
    }

    // MARK: - The Temper persona, whole

    func testTheTemperPersonaIsTheWholeForkDevice() async throws {
        // One test for the three things `.temper` has to be at once: the fork
        // surface present, the name ticket 18 recognises, and the bundled layout.
        let harness = SyntheticDeviceHarness(persona: .temper)
        let info = try await harness.connect()

        XCTAssertEqual(info.name, "RanTemper", "the firmware's CONFIG_ZMK_KEYBOARD_NAME")
        XCTAssertEqual(info.name, TemperProfile.deviceName)

        let layouts = try await harness.client.getPhysicalLayouts()
        XCTAssertEqual(layouts.layouts, [TemperLayout.physicalLayout], "the bundled Temper layout")

        let probed = await harness.client.probedCapabilities()
        XCTAssertEqual(probed?.combos, .supported)
        XCTAssertEqual(probed?.customBehaviors, .supported)

        // Not a zero-capacity stub: the fork half holds the pools the firmware
        // reports, so tickets 15 and 16 have something real to build against.
        let combos = try await harness.getCombos()
        XCTAssertEqual(combos.maxCombos, TemperForkPool.comboCapacity)
        let pool = try await harness.getCustomBehaviors()
        XCTAssertEqual(pool.max, TemperForkPool.customBehaviourCapacity)
    }

    func testALockedTemperIsStillTheWholeForkDevice() async throws {
        // Personas compose, and the fork half does not depend on the lock: a
        // freshly booted Temper is locked AND has both pools.
        let harness = SyntheticDeviceHarness(persona: .lockedTemper)
        let info = try await harness.client.getDeviceInfo()
        XCTAssertEqual(info.name, "RanTemper")
        let lockState = try await harness.client.getLockState()
        XCTAssertEqual(lockState, .locked)

        let combos = try await harness.getCombos()
        XCTAssertEqual(combos.maxCombos, TemperForkPool.comboCapacity)
        let pool = try await harness.getCustomBehaviors()
        XCTAssertEqual(pool.max, TemperForkPool.customBehaviourCapacity)

        // And a fork write is refused while the keyboard is locked.
        do {
            _ = try await harness.addCombo(validCombo())
            XCTFail("a locked keyboard must refuse a combo write")
        } catch {
            XCTAssertEqual(error as? StudioError, .unlockRequired)
        }
    }

    // MARK: - Stock serves none of the fork

    func testAStockPersonaServesNoTagOfEitherForkSubsystem() async throws {
        // Not just the two probes: a capability is a whole subsystem, and a stock
        // keyboard answers every tag in it — reads and writes alike — with
        // RPC_NOT_FOUND, which is the only "unsupported" this protocol has
        // (ADR 0002).
        let harness = SyntheticDeviceHarness(persona: .stockUpstream)
        try await harness.connect()

        let combos = validCombo()
        let forkOnlyRequests: [(String, Zmk_Studio_Request)] = [
            ("get_combos", .with { $0.combos = .with { $0.getCombos = true } }),
            ("set_combo", .with {
                $0.combos = .with { $0.setCombo = .with { $0.index = 0; $0.combo = combos } }
            }),
            ("add_combo", .with { $0.combos = .with { $0.addCombo = .with { $0.combo = combos } } }),
            ("remove_combo", .with { $0.combos = .with { $0.removeCombo = .with { $0.index = 0 } } }),
            ("combos.check_unsaved_changes", .with {
                $0.combos = .with { $0.checkUnsavedChanges = true }
            }),
            ("get_custom_behaviors", .with { $0.behaviors = .with { $0.getCustomBehaviors = true } }),
            ("set_custom_behavior", .with {
                $0.behaviors = .with { $0.setCustomBehavior = .with { $0.id = 15 } }
            }),
            ("add_custom_behavior", .with {
                $0.behaviors = .with {
                    $0.addCustomBehavior = .with {
                        $0.kind = "hold-tap"
                        $0.displayName = "nope"
                    }
                }
            }),
            ("remove_custom_behavior", .with {
                $0.behaviors = .with { $0.removeCustomBehavior = .with { $0.id = 15 } }
            }),
            ("behaviors.check_unsaved_changes", .with {
                $0.behaviors = .with { $0.checkUnsavedChanges = true }
            }),
        ]

        for (name, request) in forkOnlyRequests {
            do {
                _ = try await harness.client.request(request)
                XCTFail("a stock keyboard has no \(name)")
            } catch {
                XCTAssertEqual(error as? StudioError, .rpcNotFound, "\(name) is not a stock tag")
            }
        }

        // And nothing was stored behind the refusals.
        let storedCombos = await harness.session.device.combos
        XCTAssertTrue(storedCombos.isEmpty)
        let slots = await harness.session.device.customBehaviours
        XCTAssertTrue(slots.allSatisfy { !$0.isClaimed })
    }

    func testAStockKeyboardCanAlsoStartLocked() async throws {
        // Personas compose: the spec's two dimensions are independent, and a
        // locked stock keyboard is an ordinary combination.
        let harness = SyntheticDeviceHarness(persona: .lockedStockUpstream)

        // Reads still work while locked, so the probe answers before any question
        // of unlocking comes up.
        let probed = try await harness.client.probeCapabilities()
        XCTAssertEqual(probed.combos, .unsupported)
        XCTAssertEqual(probed.customBehaviors, .unsupported)

        do {
            _ = try await harness.client.setLayerBinding(
                layerID: 0,
                keyPosition: 0,
                binding: TemperBinding.kp(.escape).proto
            )
            XCTFail("a locked keyboard must refuse a write")
        } catch {
            XCTAssertEqual(error as? StudioError, .unlockRequired)
        }

        let updates = await harness.lockStateUpdates()
        await harness.session.simulateUnlockGesture()
        let announced = await nextElement(
            from: updates,
            awaited: "lock_state_changed announcement for the unlock gesture"
        )
        XCTAssertEqual(announced, .unlocked)

        let result = try await harness.client.setLayerBinding(
            layerID: 0,
            keyPosition: 0,
            binding: TemperBinding.kp(.escape).proto
        )
        XCTAssertEqual(result, .setLayerBindingRespOk)
    }

    // MARK: - Requests the device cannot honour

    func testARequestWithNoSubsystemIsRefusedWithATypedError() async throws {
        let harness = SyntheticDeviceHarness()

        do {
            _ = try await harness.client.request(Zmk_Studio_Request())
            XCTFail("a request with no subsystem names nothing the device serves")
        } catch {
            XCTAssertEqual(
                error as? StudioError,
                .rpcNotFound,
                "a request naming no subsystem is not something this keyboard serves"
            )
        }

        // The session is unharmed: the next question is answered.
        let info = try await harness.client.getDeviceInfo()
        XCTAssertEqual(info.name, "RanTemper")
    }

    func testPayloadsThatAreNotRequestsGetADecodeFailure() async throws {
        let harness = SyntheticDeviceHarness()

        let responses = await harness.session.device.receive([0xFF, 0xFF, 0xFF])
        XCTAssertEqual(responses, [StudioReply.decodeFailure()])
        XCTAssertEqual(
            responses.first?.requestResponse.meta.simpleError,
            .msgDecodeFailed,
            "the firmware's answer to bytes it cannot parse"
        )
        XCTAssertEqual(
            responses.first?.requestResponse.requestID,
            0,
            "the id was in the bytes that failed to parse, so the refusal has none to name"
        )
        let log = await harness.session.device.requestLog
        XCTAssertTrue(log.isEmpty, "undecodable bytes are not a request the device answered")
    }

    func testAMalformedFrameDoesNotStopTheDevice() async throws {
        let harness = SyntheticDeviceHarness()
        _ = try await harness.client.getDeviceInfo()

        // A Frame that never ends, written straight onto the client's end of the
        // pipe as a desynchronised peer would leave it.
        try await harness.session.clientTransport.write([FrameCodec.startOfFrame, 0x00])

        // The device's decoder resynchronises on the next Frame's SOF, so the
        // conversation continues rather than wedging.
        let info = try await harness.client.getDeviceInfo()
        XCTAssertEqual(info.name, "RanTemper")
        let log = await harness.session.device.requestLog
        XCTAssertEqual(log.count, 2, "only the two real requests were answered")
    }
}
