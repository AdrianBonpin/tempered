import Foundation
import Observation

/// The session's battery read-out: one read when the session becomes live, one more
/// each time the user asks, and nothing at all outside a live Bluetooth session.
///
/// ## Why a collaborator rather than properties on the session
///
/// Like `BehaviourMetadataLoader`, this is one read with one owner and three published
/// facts that travel together: what the session can offer (`session`), what the last
/// read meant (`report`), and whether a read is in flight (`isReading`). Keeping them
/// in one object makes publishing two of the three impossible, and keeps
/// `EditorSession` a state machine rather than a drawer of read-outs.
///
/// ## The gate, and why it is a value
///
/// Battery is the one device surface read outside the Studio protocol
/// ([ADR 0004](../../../../docs/adr/0004-non-rpc-device-surfaces.md)), under the rule that
/// Tempered **never connects or wakes a link to poll it**. So the first question is
/// never "what is the level" but "may this be read at all", and the answer is
/// `BatterySession`: a live Bluetooth link may, a USB-serial session cannot (no Battery
/// Service on a tty), and a Synthetic Device must not pretend. The gate is a plain
/// value derived from the session's own state, so the rule is proven in tests rather
/// than trusted to the order of a view's `if`s.
///
/// ## Ordering against the Studio channel
///
/// A battery read happens **inside** a live session, through the link that session
/// already owns — never by opening one. On a BLE link that means the read is
/// multiplexed onto the peripheral delegate the Studio transport already holds, and two
/// rules keep the Studio conversation intact: a value is routed by characteristic
/// identity (a Battery Level is never an indication), and a battery read takes the
/// link's one ATT transaction slot so no Frame write is in flight while it runs
/// (`ATTTransactionGate`, and `BLETransport+Battery.swift`). Both are below this type;
/// what this type guarantees is that no read is ever started without a live session,
/// that only one runs at a time, and that an answer which lands after the session ended
/// is thrown away.
@MainActor
@Observable
final class BatteryReadout {
    /// What the current session can offer, as far as battery goes.
    private(set) var session: BatterySession = .none

    /// What the Session section shows. Never a raw reading: `BatteryReport` decides
    /// what a level means — including the two absences and the 0% ambiguity.
    private(set) var report: BatteryReport = .notShown

    /// Whether a read is in flight, so the section can say so instead of a stale
    /// number.
    private(set) var isReading = false

    /// Whether the section draws anything for this session at all.
    var isShown: Bool { report.isShown }

    /// Whether there is anything to read: a live Bluetooth session **with** a channel
    /// to read on. The Refresh control is offered only then — a button that cannot
    /// work is worse than no button.
    var canRead: Bool { session.permitsRead && source != nil }

    /// Where a read goes, for a live Bluetooth session. `nil` for every other kind:
    /// a serial link and a Synthetic Device have no battery channel to read.
    @ObservationIgnored private var source: (any BatteryReadingSource)?

    /// Moves once per session the read-out is attached to. Answers that arrive with an
    /// old token belong to a keyboard that is no longer on screen and are discarded —
    /// the same discipline the behaviour-catalogue read uses, for the same reason.
    @ObservationIgnored private var generation = 0

    /// The read a session makes for itself when it becomes live.
    @ObservationIgnored private var firstRead: Task<Void, Never>?

    /// Nothing is known about any keyboard until a session says so.
    nonisolated init() {}

    /// Starts the read-out for a session that has just become live.
    ///
    /// - Parameters:
    ///   - session: what the session has for battery (`EditorSession.batterySession`).
    ///   - source: the live link's battery channel, `nil` when the link has none.
    ///
    /// A live Bluetooth session with a source gets one read immediately — the Session
    /// section is on screen and has nothing else to say — and no others until the user
    /// asks. Every other kind is answered here, from the gate, without touching the
    /// link: the answer is a fact about the connection, not about a read.
    func attach(_ session: BatterySession, source: (any BatteryReadingSource)?) {
        generation += 1
        firstRead?.cancel()
        firstRead = nil
        isReading = false
        self.session = session
        self.source = session.permitsRead ? source : nil
        report = .idle(session)

        guard session.permitsRead, self.source != nil else { return }
        let token = generation
        firstRead = Task { [weak self] in
            await self?.read(token: token)
        }
    }

    /// Ends the read-out, for a session that is over.
    ///
    /// The source is dropped as well as the report: a read still in flight cannot
    /// publish (its token is stale) and cannot be asked again through this object,
    /// which is what keeps a dead link from being read because a view asked.
    func detach() {
        generation += 1
        firstRead?.cancel()
        firstRead = nil
        source = nil
        session = .none
        isReading = false
        report = .notShown
    }

    /// Reads the link's Battery Service instances — the Refresh control, and the same
    /// path the session's first read takes.
    ///
    /// Refused unless a Bluetooth session is live, a source exists, and no read is
    /// already in flight. Refused means *nothing happens*: a queued second read would
    /// be a second ATT read on a link that may not carry one yet.
    func read() async {
        await read(token: generation)
    }

    private func read(token: Int) async {
        guard token == generation, session.permitsRead, let source, !isReading else { return }
        isReading = true
        let readings = await source.readBatteryLevels()

        // The last word is the session check, and it has to be: a read is a round trip
        // to a keyboard that can go away in the middle of it. By the time the answer
        // lands, `detach()` has cleared the report for a session that is over, and
        // writing it back would put a level on a screen that is no longer connected.
        guard token == generation else { return }
        report = BatteryReport.read(session, readings)
        isReading = false
    }
}
