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
    /// Both probes are reads, deliberately: a locked keyboard still answers
    /// them, so capabilities are known before any question of unlocking comes
    /// up.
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

        /// No probe has run (or it failed for another reason). Treat as
        /// unsupported.
        case unprobed
    }

    var combos: Support = .unprobed
    var customBehaviors: Support = .unprobed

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
}
