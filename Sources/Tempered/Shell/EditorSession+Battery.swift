// MARK: - Battery

/// The Session section's battery, as the session publishes it: what this link can
/// report (`batterySession`), and the read-out that owns the reads
/// (`BatteryReadout`).
///
/// Battery is deliberately **not** a route and not a toolbar item: the spec puts it in
/// the sidebar's Session section, beside the device and its lock, because it is a fact
/// about the keyboard in front of you rather than something you edit. It is read
/// outside the Studio protocol ([ADR 0004](../../../docs/adr/0004-non-rpc-device-surfaces.md)),
/// so it never appears as a protocol capability and never gates a route.
extension EditorSession {
    /// What this session has for battery.
    ///
    /// Derived from the session's own state rather than stored, so it cannot go stale:
    /// a session that is not live is `.none`, a Synthetic Device is `.synthetic` (never
    /// a battery), a serial link is `.serial` (no Battery Service on a tty), and only a
    /// live Bluetooth link is `.bluetooth` — the one kind that may be read.
    ///
    /// This is the never-connect-to-poll rule in one value: there is no case for "ask
    /// anyway", and nothing here can start a session.
    var batterySession: BatterySession {
        guard isConnected else { return .none }
        if demo != nil { return .synthetic }
        switch link {
        case .bluetooth: return .bluetooth
        case .serial: return .serial
        case nil: return .none
        }
    }
}
