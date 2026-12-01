import SwiftProtobuf
@testable import Tempered

/// A `BehaviourGateway` a test can hold open.
///
/// The model's in-flight state — "Saving…" beside disabled controls — is the one
/// thing a fast in-process Synthetic Device never lingers in long enough to
/// assert. This stub is the seam that makes it observable: it can suspend a write
/// until the test releases it, and it records what it was asked so a test can
/// prove a refused form never reached the wire.
///
/// It is also a *real* pool, in miniature: `add` claims a slot, `set` writes values
/// into it and `remove` frees it, so a model test can run a whole flow without a
/// device when the point is the model rather than the protocol.
actor StubBehaviourGateway: BehaviourGateway {
    /// What a reply does: return, throw, or (for a write) wait first.
    enum Reply<Value: Sendable>: Sendable {
        case value(Value)
        case failure(StudioError)
    }

    /// The frame budget the model splits a config write to fit.
    let maximumRequestBytes = 128

    private var claimed: [Zmk_Behaviors_CustomBehavior] = []
    private var isHoldingWrites = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// The requests that arrived, in order, as one-line descriptions.
    private(set) var log: [String] = []

    /// Optional overrides, for the failure paths.
    var poolReply: Reply<Zmk_Behaviors_CustomBehaviors>?
    var addReply: Reply<Zmk_Behaviors_AddCustomBehaviorResponse>?
    var setReply: Reply<Zmk_Behaviors_SetCustomBehaviorResponse>?

    /// The kind new claims are seeded as, and the schema they report. Defaults to
    /// the fork's hold-tap descriptor, which is what the real device serves.
    var kind = TemperCustomBehaviourKind.holdTap

    /// The pool total `pool()` reports, for the unreconciled-partition case.
    var totalCapacity = Int(TemperForkPool.customBehaviourCapacity)

    func setTotalCapacity(_ capacity: Int) {
        totalCapacity = capacity
    }

    // MARK: - Holding a write open

    /// Starts holding every write until `release()`.
    func holdWrites() {
        isHoldingWrites = true
    }

    /// Lets every held write finish, and stops holding.
    func release() {
        isHoldingWrites = false
        let pending = waiters
        waiters = []
        for waiter in pending { waiter.resume() }
    }

    private func waitIfHolding() async {
        guard isHoldingWrites else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    // MARK: - BehaviourGateway

    func pool() async throws -> Zmk_Behaviors_CustomBehaviors {
        log.append("get_custom_behaviors")
        if let poolReply {
            switch poolReply {
            case .value(let value): return value
            case .failure(let error): throw error
            }
        }
        return .with {
            $0.max = UInt32(totalCapacity)
            $0.behaviors = claimed
        }
    }

    func details(id: UInt32) async throws -> Zmk_Behaviors_GetBehaviorDetailsResponse {
        log.append("get_behavior_details(\(id))")
        guard claimed.contains(where: { $0.id == id }) else { throw StudioError.rpcNotFound }
        return .with {
            $0.id = id
            $0.displayName = claimed.first { $0.id == id }?.displayName ?? ""
            $0.metadata = kind.parameterMetadata
        }
    }

    func add(
        kind requestedKind: String,
        displayName: String,
        config: [Zmk_Behaviors_ConfigField]
    ) async throws -> Zmk_Behaviors_AddCustomBehaviorResponse {
        log.append("add(\(requestedKind))")
        await waitIfHolding()
        if let addReply {
            switch addReply {
            case .value(let value): return value
            case .failure(let error): throw error
            }
        }

        guard requestedKind == kind.rawValue else {
            return .with { $0.err = .addCustomBehaviorErrNoSpace }
        }
        let id = (claimed.map(\.id).max() ?? 14) + 1
        var behaviour = kind.reportedBehaviour(id: id)
        behaviour.displayName = displayName
        behaviour.config = behaviour.config.map { field in
            var field = field
            if let seeded = config.first(where: { $0.key == field.key }) {
                field.value = seeded.value
            }
            return field
        }
        claimed.append(behaviour)
        return .with { $0.ok = .with { $0.id = id; $0.behavior = behaviour } }
    }

    func set(
        id: UInt32,
        config: [Zmk_Behaviors_ConfigField],
        displayName: String?
    ) async throws -> Zmk_Behaviors_SetCustomBehaviorResponse {
        log.append("set(\(id))")
        await waitIfHolding()
        if let setReply {
            switch setReply {
            case .value(let value): return value
            case .failure(let error): throw error
            }
        }

        guard let index = claimed.firstIndex(where: { $0.id == id }) else {
            return .setCustomBehaviorRespNotFound
        }
        for field in config {
            guard let fieldIndex = claimed[index].config.firstIndex(where: { $0.key == field.key }) else {
                continue
            }
            claimed[index].config[fieldIndex].value = field.value
        }
        if let displayName {
            claimed[index].displayName = displayName
        }
        return .setCustomBehaviorRespOk
    }

    func remove(id: UInt32) async throws -> Zmk_Behaviors_RemoveCustomBehaviorResponse {
        log.append("remove(\(id))")
        await waitIfHolding()
        guard claimed.contains(where: { $0.id == id }) else {
            return .with { $0.err = .removeCustomBehaviorErrNotFound }
        }
        claimed.removeAll { $0.id == id }
        return .with { $0.ok = Zmk_Behaviors_RemoveCustomBehaviorOk() }
    }

    // MARK: - Inspecting what the stub holds

    /// The claimed behaviours as the stub would report them.
    func reported() -> [Zmk_Behaviors_CustomBehavior] {
        claimed
    }

    /// One field's value, as it stands now.
    func value(of key: String, in id: UInt32) -> Zmk_Behaviors_ConfigValue? {
        claimed.first { $0.id == id }?.config.first { $0.key == key }?.value
    }

    /// Whether a request naming `prefix` ever arrived.
    func received(_ prefix: String) -> Bool {
        log.contains { $0.hasPrefix(prefix) }
    }
}
