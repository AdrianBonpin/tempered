import SwiftProtobuf
@testable import Tempered

/// A Synthetic Device with a live `StudioClient` on the other end of the pipe —
/// the fixture the device's own tests drive, and the shape Demo Mode will use.
///
/// Keep it alive for the test's duration: the session owns the link, and a
/// released session closes it (which is the right behaviour, and a confusing way
/// to fail a test).
///
/// The client uses the real `SystemDeadlineScheduler` on purpose. Nothing here
/// is meant to time out, so the real clock only ever disarms; a device that
/// stopped answering would fail the test with a typed timeout instead of hanging
/// it, which is the opposite of what a hand-fired scheduler would do.
final class SyntheticDeviceHarness {
    let session: SyntheticDeviceSession
    let client: StudioClient

    init(persona: SyntheticDevicePersona = .temper) {
        session = SyntheticDeviceSession(persona: persona)
        client = StudioClient(
            transport: session.clientTransport,
            deadlines: SystemDeadlineScheduler()
        )
    }

    /// Runs the handshake a real session runs before it edits: device info, lock
    /// state, then the capability probes. Not ceremony — the client fails closed
    /// on writes until it has been told the lock state, so an edit before this
    /// is refused locally (which is the behaviour ticket 05 pinned).
    @discardableResult
    func connect() async throws -> Zmk_Core_GetDeviceInfoResponse {
        let info = try await client.getDeviceInfo()
        _ = try await client.getLockState()
        _ = try await client.probeCapabilities()
        return info
    }

    /// Sends one request straight to the device, bypassing the client — for
    /// asserting the device's own behaviour where the client's local gate would
    /// otherwise answer first.
    func send(_ request: Zmk_Studio_Request) async -> [Zmk_Studio_Response] {
        let payload: [UInt8] = (try? request.serializedBytes()) ?? []
        return await session.device.receive(payload)
    }

    // MARK: - Reading the client's streams
    //
    // Always through a `DeadlinedStream`: an element that was lost and one that
    // has not arrived look identical to an unbounded read, so the deadline is
    // what turns "the device dropped the notification" into a failure with a
    // name instead of a hung suite.

    /// The client's unsolicited notifications, read with a deadline.
    func notifications() async -> DeadlinedStream<StudioNotification> {
        await DeadlinedStream(client.notifications())
    }

    /// The client's lock-state changes, read with a deadline.
    func lockStateUpdates() async -> DeadlinedStream<StudioLockState> {
        await DeadlinedStream(client.lockStateUpdates())
    }
}

// MARK: - Layer requests
//
// Written out longhand, in the test target, so the device is tested through the
// same generic door a client uses rather than through helpers invented for it.
// Ticket 12 gives these calls a typed home on `StudioClient`.

extension SyntheticDeviceHarness {
    /// A request/reply pair for the keymap subsystem, decoded.
    func keymap(_ request: Zmk_Keymap_Request) async throws -> Zmk_Keymap_Response {
        let reply = try await client.request(.with { $0.keymap = request })
        guard case .keymap(let response) = reply.subsystem else {
            throw StudioError.unexpectedResponse
        }
        return response
    }

    func addLayer() async throws -> Zmk_Keymap_AddLayerResponse {
        let response = try await keymap(.with { $0.addLayer = Zmk_Keymap_AddLayerRequest() })
        guard case .addLayer(let result) = response.responseType else {
            throw StudioError.unexpectedResponse
        }
        return result
    }

    func removeLayer(at index: UInt32) async throws -> Zmk_Keymap_RemoveLayerResponse {
        let response = try await keymap(
            .with { $0.removeLayer = .with { $0.layerIndex = index } }
        )
        guard case .removeLayer(let result) = response.responseType else {
            throw StudioError.unexpectedResponse
        }
        return result
    }

    func restoreLayer(id: UInt32, at index: UInt32) async throws -> Zmk_Keymap_RestoreLayerResponse {
        let response = try await keymap(
            .with {
                $0.restoreLayer = .with {
                    $0.layerID = id
                    $0.atIndex = index
                }
            }
        )
        guard case .restoreLayer(let result) = response.responseType else {
            throw StudioError.unexpectedResponse
        }
        return result
    }

    func setLayerProps(id: UInt32, name: String) async throws -> Zmk_Keymap_SetLayerPropsResponse {
        let response = try await keymap(
            .with {
                $0.setLayerProps = .with {
                    $0.layerID = id
                    $0.name = name
                }
            }
        )
        guard case .setLayerProps(let result) = response.responseType else {
            throw StudioError.unexpectedResponse
        }
        return result
    }

    func saveChanges() async throws -> Zmk_Keymap_SaveChangesResponse {
        let response = try await keymap(.with { $0.saveChanges = true })
        guard case .saveChanges(let result) = response.responseType else {
            throw StudioError.unexpectedResponse
        }
        return result
    }

    /// `keymap.move_layer` — reorder by position in the reported layer list.
    func moveLayer(from startIndex: UInt32, to destinationIndex: UInt32) async throws
        -> Zmk_Keymap_MoveLayerResponse
    {
        let response = try await keymap(
            .with {
                $0.moveLayer = .with {
                    $0.startIndex = startIndex
                    $0.destIndex = destinationIndex
                }
            }
        )
        guard case .moveLayer(let result) = response.responseType else {
            throw StudioError.unexpectedResponse
        }
        return result
    }

    /// `keymap.set_active_physical_layout` — index into the reported layout list.
    func setActivePhysicalLayout(_ index: UInt32) async throws
        -> Zmk_Keymap_SetActivePhysicalLayoutResponse
    {
        let response = try await keymap(
            .with { $0.setActivePhysicalLayout = index }
        )
        guard case .setActivePhysicalLayout(let result) = response.responseType else {
            throw StudioError.unexpectedResponse
        }
        return result
    }

    func discardChanges() async throws {
        let response = try await keymap(.with { $0.discardChanges = true })
        guard case .discardChanges = response.responseType else {
            throw StudioError.unexpectedResponse
        }
    }

    /// The keymap's unsaved-changes flag, as the keyboard reports it.
    func hasUnsavedChanges() async throws -> Bool {
        let response = try await keymap(.with { $0.checkUnsavedChanges = true })
        guard case .checkUnsavedChanges(let hasUnsavedChanges) = response.responseType else {
            throw StudioError.unexpectedResponse
        }
        return hasUnsavedChanges
    }
}
