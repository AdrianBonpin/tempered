import SwiftProtobuf

/// One fork-only surface the Capability Probe asks about.
///
/// The stock firmware lacks both; the `danielsvane` fork the Temper runs has
/// them. There is no version to compare — asking and reading the answer is the
/// only mechanism there is (ADR 0002).
enum StudioCapability: Sendable, CaseIterable {
    /// The `combos` subsystem: `combos.get_combos`.
    case combos

    /// Runtime-configurable behaviour instances: `behaviors.get_custom_behaviors`.
    case customBehaviors

    /// The read that proves the capability exists.
    ///
    /// A read, deliberately — but that is **not** a licence to probe a locked
    /// keyboard for free: both tags are `ZMK_STUDIO_RPC_HANDLER_SECURED` in the
    /// firmware, and a locked keyboard answers `UNLOCK_REQUIRED` for a secured
    /// tag before the handler runs (`app/src/studio/rpc.c`). So this request is a
    /// read that a lock can still refuse, which is exactly why
    /// `ProbedCapabilities.deferredUntilUnlock` exists.
    var probeRequest: Zmk_Studio_Request {
        switch self {
        case .combos:
            .with { $0.combos = .with { $0.getCombos = true } }
        case .customBehaviors:
            .with { $0.behaviors = .with { $0.getCustomBehaviors = true } }
        }
    }
}

/// What the keyboard admitted to when asked — the app's only source of feature
/// truth (ADR 0002).
///
/// Routes and controls derive their availability from this set, never from a
/// firmware version and never from an assumption. A capability that was not
/// probed is not supported: absent evidence is not consent.
struct ProbedCapabilities: Sendable, Equatable {
    /// One probe's verdict.
    enum Support: Sendable, Equatable {
        /// The probe was answered: the surface exists.
        case supported

        /// The keyboard answered `RPC_NOT_FOUND`: it does not have this surface.
        case unsupported

        /// No verdict: the probe has not run, or it was refused with
        /// `UNLOCK_REQUIRED` because the keyboard is locked. Treat as
        /// unsupported until something settles it — `deferredUntilUnlock` says
        /// which of the two it was.
        case unprobed
    }

    var combos: Support = .unprobed
    var customBehaviors: Support = .unprobed

    /// The capabilities whose probe a **locked** keyboard refused, in
    /// `StudioCapability.allCases` order.
    ///
    /// `.unprobed` cannot say why a capability is unproven — "no probe has run"
    /// and "one ran while the keyboard was locked" look identical — and the
    /// difference decides what the app does next: unlocking settles the second
    /// without any further question, while the first still needs a probe. So the
    /// deferral is carried beside the verdicts rather than inferred from them.
    ///
    /// Empty means nothing is waiting: every capability either got a verdict or
    /// was never asked.
    var deferredUntilUnlock: [StudioCapability] = []

    /// Whether a locked keyboard still owes an answer for something.
    var awaitsUnlock: Bool { !deferredUntilUnlock.isEmpty }

    func support(for capability: StudioCapability) -> Support {
        switch capability {
        case .combos: combos
        case .customBehaviors: customBehaviors
        }
    }

    /// Whether the keyboard proved it has `capability`.
    func supports(_ capability: StudioCapability) -> Bool {
        support(for: capability) == .supported
    }

    /// Records one probe's answer.
    ///
    /// `.unprobed` is the deferral: the keyboard refused to answer because it was
    /// locked, so the capability joins `deferredUntilUnlock` and is re-probed
    /// after the unlock. Anything else settles it and removes it from that list.
    mutating func record(_ verdict: Support, for capability: StudioCapability) {
        switch capability {
        case .combos: combos = verdict
        case .customBehaviors: customBehaviors = verdict
        }

        var deferred = Set(deferredUntilUnlock)
        if verdict == .unprobed {
            deferred.insert(capability)
        } else {
            deferred.remove(capability)
        }
        // Rebuilt from `allCases` so the list's order is a property of the type,
        // not of the order the probes happened to run in.
        deferredUntilUnlock = StudioCapability.allCases.filter { deferred.contains($0) }
    }
}
