import Foundation

/// What a route's pool model says about a write: the one on the wire, and the last
/// answer it got.
///
/// ## Why these two types are shared, and what is not
///
/// The Combos route and the Behaviours route are two pools of **Slots** edited by
/// two forms, and they ask the same two questions in the same words: "is a write in
/// flight, and what is it doing?" and "what did the keyboard last refuse, and with
/// which code?". Written twice, those two types drifted only in their doc comments
/// — including `Severity`, the `isInFlight` test and the shape of the notice card —
/// which is how a fix in one route silently misses the other.
///
/// What is **not** shared is the copy: each model composes the strip's sentence,
/// because only it knows the noun ("the combo", "a hold-tap") and the device's own
/// kind name. So `InFlightWrite` carries a finished label rather than a verb, and a
/// model cannot produce a sentence about the wrong pool.
///
/// These live here rather than in either model because neither route owns them:
/// `CombosModel.Write` and `BehavioursModel.Write` were the same three cases with
/// different payload types, and a third pool would have made a third copy.

/// The write a pool model is waiting on, and the line that says so.
///
/// Four states, not three booleans: idle, and one case per verb, so a view can ask
/// `isInFlight` for "disable everything" without knowing which verb is running, and
/// the strip can print the model's own sentence without a second switch.
enum InFlightWrite: Equatable {
    /// Nothing is on the wire.
    case idle

    /// The keyboard is being asked to create a slot.
    case creating(label: String)

    /// The keyboard is being asked to write an existing slot.
    case saving(label: String)

    /// The keyboard is being asked to free a slot.
    case removing(label: String)

    /// Whether a write is on the wire right now — the one question every control
    /// asks before it offers another.
    var isInFlight: Bool { self != .idle }

    /// What the in-flight strip says, in the words of the model that set it.
    var label: String? {
        switch self {
        case .idle: nil
        case .creating(let label), .saving(let label), .removing(let label): label
        }
    }
}

/// A refusal or a piece of news, in the user's words, with the protocol's own code
/// beside it when the device was the one that refused.
///
/// The code is shown, not translated away: the typed answer is the truth and the
/// sentence is only a reading of it.
struct Notice: Equatable {
    /// Whether the keyboard refused something, or merely said something.
    enum Severity: Equatable {
        /// News the user asked for — a save that landed, a pool that was re-read.
        case information

        /// The keyboard said no. Drawn as a refusal, and never dismissed as
        /// reassurance.
        case refusal
    }

    let severity: Severity
    let message: String

    /// The protocol's code, e.g. `ADD_COMBO_ERR_INVALID_PARAMETERS`, or `nil` when
    /// the failure was the client's own (a timeout, a dead link).
    let code: String?
}
