/// Policy for one `StudioClient`: how long a request may wait, and how large a
/// request may be.
///
/// Both are the client's own decisions. The protocol promises nothing about the
/// firmware's buffers or timing, so nothing here is derived from them — see
/// `maximumRequestBytes` and `requestTimeout`.
struct StudioClientConfiguration: Sendable, Equatable {
    /// How long an unanswered request waits before it fails with
    /// `StudioError.timedOut(after:)`.
    ///
    /// Five seconds is generous for a keyboard on a healthy link (answers are
    /// tens of milliseconds) and short enough that a stalled peer surfaces as a
    /// visible failure rather than a spinning UI. The value is passed to the
    /// injected `DeadlineScheduling`, so tests prove the policy without waiting.
    var requestTimeout: Duration = .seconds(5)

    /// How long **Restore Stock Settings** (`core.reset_settings`) waits for the keyboard to
    /// acknowledge it.
    ///
    /// Its own budget because a reset is not an everyday request: the firmware's handler
    /// rewrites every editable subsystem's NVS, and a keyboard that takes seconds over that
    /// is working rather than stalled. Judging it by the five-second global timeout is the
    /// bug this value exists to fix — a reset that succeeded was reported as a failure
    /// (v2 spec, Open Question 3).
    ///
    /// Thirty seconds is the spec's working number, bounded by measurement on real hardware.
    /// It is a **wait, not a proof**: the verdict is read back from the keyboard afterwards,
    /// so a reset whose acknowledgement lands late is still reported from what the keyboard
    /// says. The read-back, not this number, is the guarantee.
    var resetSettingsTimeout: Duration = .seconds(30)

    /// Largest serialized request payload — one protobuf `zmk.studio.Request`,
    /// before framing — the client will put on the wire.
    ///
    /// The protocol says nothing about the firmware's receive buffer, and the
    /// client must never assume one (spec: "never assume firmware buffer
    /// sizes"). So this is a deliberately small client-side policy rather than a
    /// number read off some firmware build:
    ///
    /// - Every request this client issues is a protocol tag plus a handful of
    ///   scalars — two or three dozen bytes at most — and framing adds at most
    ///   one byte per reserved byte, never a length field.
    /// - 128 bytes leaves room for the largest request the editor makes (a
    ///   behaviour-config write) while staying inside any buffer sized for a
    ///   single protobuf message.
    ///
    /// A larger request is refused with `StudioError.requestTooLarge` before the
    /// transport sees a byte, so an outsized edit fails loudly here instead of
    /// being truncated or ignored by the keyboard.
    var maximumRequestBytes: Int = 128
}
