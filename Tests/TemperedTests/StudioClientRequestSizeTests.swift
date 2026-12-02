import XCTest
@testable import Tempered

/// Proves the request size cap (ticket 05, criterion 6): requests are small by
/// policy, and an outsized one is refused by the client before the transport
/// sees a byte — no frame trusts a firmware buffer size to be large.
final class StudioClientRequestSizeTests: XCTestCase {
    func testAnOversizedRequestIsRefusedBeforeItReachesTheTransport() async throws {
        let transport = ScriptedTransport()
        let deadlines = ManualDeadlineScheduler()
        let client = StudioClient(transport: transport, deadlines: deadlines)
        try await unlock(client, over: transport)

        // A behaviour that fits the protocol but not the client's policy: a huge
        // display name in add_custom_behavior.
        let oversized = Zmk_Studio_Request.with {
            $0.behaviors = .with {
                $0.addCustomBehavior = .with {
                    $0.kind = "hold-tap"
                    $0.displayName = String(repeating: "x", count: 300)
                }
            }
        }

        do {
            _ = try await client.request(oversized)
            XCTFail("an oversized request must be refused")
        } catch {
            guard case .requestTooLarge(let bytes, let limit)? = error as? StudioError else {
                return XCTFail("expected requestTooLarge, got \(error)")
            }
            XCTAssertEqual(limit, 128, "the documented conservative cap")
            XCTAssertGreaterThan(bytes, limit)
        }

        let written = await transport.writtenFrames
        XCTAssertEqual(written.count, 1, "only the lock query may have been written")
        XCTAssertEqual(deadlines.armedCount, 0, "a refused request arms no deadline")
    }

    func testTheCapAppliesToThePayloadNotToFraming() async throws {
        // A fresh client's first request id is 1, which makes `get_lock_state`
        // exactly six payload bytes:
        //   08 01            request_id = 1
        //   1A 02 10 01      core.get_lock_state = true
        let cap = 6

        let acceptedTransport = ScriptedTransport()
        let accepted = StudioClient(
            transport: acceptedTransport,
            deadlines: ManualDeadlineScheduler(),
            configuration: .init(maximumRequestBytes: cap)
        )
        let pending = Task { try await accepted.getLockState() }
        await acceptedTransport.waitForWrites(1)
        let sentID = await acceptedTransport.requestID(at: 0)
        try await acceptedTransport.send(
            .lockState(requestID: try XCTUnwrap(sentID), state: .zmkStudioCoreLockStateUnlocked)
        )
        _ = try await pending.value

        let written = await acceptedTransport.writtenFrames
        let frame = try XCTUnwrap(written.first)
        let payloads = try FrameCodec.decode(frame)
        XCTAssertEqual(payloads.first?.count, cap, "the cap is measured on the payload")
        XCTAssertGreaterThan(frame.count, cap, "the frame on the wire is larger: SOF, EOF and stuffing")

        // One byte tighter and the same request is refused, so the boundary is
        // the payload size and not the wire size.
        let refusedTransport = ScriptedTransport()
        let refused = StudioClient(
            transport: refusedTransport,
            deadlines: ManualDeadlineScheduler(),
            configuration: .init(maximumRequestBytes: cap - 1)
        )
        do {
            _ = try await refused.getLockState()
            XCTFail("a payload at limit + 1 must be refused")
        } catch {
            XCTAssertEqual(
                error as? StudioError,
                .requestTooLarge(bytes: cap, limit: cap - 1)
            )
        }
        let refusedWrites = await refusedTransport.writtenFrames
        XCTAssertTrue(refusedWrites.isEmpty)
    }

    func testTheSizeCapIsExposedWithItsDocumentedDefault() async throws {
        let client = StudioClient(
            transport: ScriptedTransport(),
            deadlines: ManualDeadlineScheduler()
        )
        XCTAssertEqual(client.configuration.maximumRequestBytes, 128)
        XCTAssertEqual(client.configuration.requestTimeout, .seconds(5))
    }

    // MARK: - Helpers

    /// Runs a `get_lock_state` round trip so writes are permitted.
    private func unlock(_ client: StudioClient, over transport: ScriptedTransport) async throws {
        let query = Task { try await client.getLockState() }
        await transport.waitForWrites(1)
        let sentID = await transport.requestID(at: 0)
        try await transport.send(
            .lockState(requestID: try XCTUnwrap(sentID), state: .zmkStudioCoreLockStateUnlocked)
        )
        _ = try await query.value
    }
}
