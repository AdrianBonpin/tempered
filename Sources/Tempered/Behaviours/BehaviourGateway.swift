import SwiftProtobuf

/// The four runtime-behaviour requests the Behaviours route makes, behind a
/// protocol.
///
/// Why a protocol and not the `StudioClient` directly: the route's model owns
/// state the user watches — a write that is in flight, a refusal, availability
/// after a `NO_SPACE` — and those are exactly the states a fast in-process
/// Synthetic Device never lingers in. A seam here lets a test hold a reply open
/// and assert that the form says "Saving…" and that nothing else is offered while
/// it waits (spec: "the UI never blocks on RPC I/O; in-flight writes visibly in
/// flight"), and it lets the round-trip tests run the same model against the real
/// client over the real transport.
///
/// The shape is the wire's, deliberately: each method returns the protocol's own
/// reply type rather than a translated one, so the model is the only place that
/// decides what a `NOT_FOUND` or a `NO_SPACE` means to a person.
///
/// `Sendable` because the model is `@MainActor` and the implementation is an
/// actor: every call is an `await` away from the main thread, so no UI
/// interaction ever waits on a request.
protocol BehaviourGateway: Sendable {
    /// The client's own frame budget for one request, so a config write can be
    /// split to fit it rather than handed to the transport oversized.
    ///
    /// Read from `StudioClientConfiguration` rather than assumed, because the cap
    /// is the client's policy and this route must not carry a second copy of it.
    var maximumRequestBytes: Int { get }

    /// `behaviors.get_custom_behaviors`.
    func pool() async throws -> Zmk_Behaviors_CustomBehaviors

    /// `behaviors.get_behavior_details` — for the read-only sub-binding display.
    func details(id: UInt32) async throws -> Zmk_Behaviors_GetBehaviorDetailsResponse

    /// `behaviors.add_custom_behavior`.
    func add(kind: String, displayName: String, config: [Zmk_Behaviors_ConfigField]) async throws
        -> Zmk_Behaviors_AddCustomBehaviorResponse

    /// `behaviors.set_custom_behavior`.
    func set(id: UInt32, config: [Zmk_Behaviors_ConfigField], displayName: String?) async throws
        -> Zmk_Behaviors_SetCustomBehaviorResponse

    /// `behaviors.remove_custom_behavior`.
    func remove(id: UInt32) async throws -> Zmk_Behaviors_RemoveCustomBehaviorResponse
}

/// The live gateway: the session's `StudioClient`, unchanged.
///
/// Nothing is cached or second-guessed here. The client's lock gate, timeout and
/// request-size cap apply to every call, and a locked keyboard refuses a write
/// through this type exactly as it does through any other.
struct StudioBehaviourGateway: BehaviourGateway {
    let client: StudioClient

    /// `StudioClient.configuration` is `nonisolated`, so this needs no `await`.
    var maximumRequestBytes: Int { client.configuration.maximumRequestBytes }

    func pool() async throws -> Zmk_Behaviors_CustomBehaviors {
        try await client.getCustomBehaviors()
    }

    func details(id: UInt32) async throws -> Zmk_Behaviors_GetBehaviorDetailsResponse {
        try await client.getBehaviorDetails(id: id)
    }

    func add(
        kind: String,
        displayName: String,
        config: [Zmk_Behaviors_ConfigField]
    ) async throws -> Zmk_Behaviors_AddCustomBehaviorResponse {
        try await client.addCustomBehavior(kind: kind, displayName: displayName, config: config)
    }

    func set(
        id: UInt32,
        config: [Zmk_Behaviors_ConfigField],
        displayName: String?
    ) async throws -> Zmk_Behaviors_SetCustomBehaviorResponse {
        try await client.setCustomBehavior(id: id, config: config, displayName: displayName)
    }

    func remove(id: UInt32) async throws -> Zmk_Behaviors_RemoveCustomBehaviorResponse {
        try await client.removeCustomBehavior(id: id)
    }
}

/// The Behaviours route needs the session's client and nothing else from it.
///
/// An extension in this file rather than a member on `EditorSession`, so the route
/// adds to the session's surface without editing the session's body (the Keymap
/// canvas is being built at the same time and reads the same client). Reading the
/// client is safe: every call is `await`ed on the actor, so no view body performs
/// protocol work and nothing blocks the main thread.
extension EditorSession {
    /// A gateway onto this session's client, or `nil` when there is no live
    /// session (a route cannot be open without one).
    var behaviourGateway: (any BehaviourGateway)? {
        client.map(StudioBehaviourGateway.init(client:))
    }
}
