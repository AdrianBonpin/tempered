import Foundation

/// How a session is being asked to end, when it cannot end yet.
///
/// Two questions with one answer shape: a **quit** (`NSApplication` asked, and
/// macOS is holding the termination) and a **disconnect** (the user left Demo
/// Mode, or a later ticket's Disconnect control) both lose the same thing — the
/// RAM-only edits — so both raise the same warning and offer the same three
/// choices. The copy differs; the decision does not.
enum EndingRequest: Equatable, Sendable {
    /// The user is leaving the session; the app stays running.
    case disconnect

    /// macOS asked to terminate; the app is waiting for the answer.
    case quit

    /// Whether this is the quit question, which is the one macOS is blocked on.
    var isQuit: Bool { self == .quit }
}

/// What the user chose when a session was about to end with unsaved changes.
enum EndingResolution: Equatable, Sendable {
    /// Write every unsaved subsystem to NVS, then end.
    case save

    /// Reload every unsaved subsystem from NVS, then end.
    case discard

    /// Do not end. The session stays exactly as it was — including the edits.
    case cancel
}

// MARK: - Unsaved Changes: save, discard, and ending the session

/// The session's three verbs over its **Unsaved Changes**, and the two ways a
/// session can be asked to end.
///
/// A separate file because it is a separate reason to change: the copy, the
/// confirmations and the ordering rules here follow the Unsaved Changes
/// vocabulary, the Save/Discard protocol, and AppKit's termination — not the
/// connect sequence, the transports, or the lock. `EditorSession.swift` decides
/// when a session starts and stops; this decides what happens when someone asks
/// it to stop while the keyboard is holding edits.
extension EditorSession {
    /// **Save**: write every unsaved subsystem to the keyboard's NVS.
    ///
    /// The indicator does not clear here, and cannot be made to: `save_changes`
    /// returning means NVS was written, and the keyboard's own
    /// `unsaved_changes_status_changed(false)` is what says so on screen. A device
    /// that answers the save and never announces leaves the bar standing, which is
    /// the truthful picture rather than a hopeful one.
    func saveUnsavedChanges() async {
        guard let client else { return }
        await unsavedChanges.save(using: client)
    }

    /// **Discard Unsaved Changes**: reload every unsaved subsystem from NVS.
    ///
    /// Two consequences beyond the flags, and both matter:
    ///
    /// - Every route's document is now stale — the keyboard's RAM is what its NVS
    ///   holds — so the session publishes a new `documentGeneration` and the canvas
    ///   re-reads (`KeymapRouteView`).
    /// - The undo history described state that no longer exists. The canvas drops it
    ///   as soon as `unsavedChanges.discardGeneration` moves, so ⌘Z cannot resurrect
    ///   a change the user just discarded (`KeymapModel.discardEdits`).
    func discardUnsavedChanges() async {
        guard let client else { return }
        await unsavedChanges.discard(using: client)
        guard unsavedChanges.failure == nil else { return }
        bumpDocumentGeneration()
    }

    /// The user asked to leave the session.
    ///
    /// Ends it immediately when nothing would be lost. When the keyboard is
    /// holding RAM-only edits it raises the warning instead and returns: the caller
    /// is a button, and the answer comes back through `resolveEnding`.
    ///
    /// The one caller is the Disconnect control — a toolbar button and an app-menu
    /// item, which is why this is a session verb rather than a view's action: the two
    /// controls and the confirm they raise must not be able to disagree about what
    /// ending means (ticket 06).
    func requestDisconnect() {
        guard !unsavedChanges.isClean else {
            leave()
            return
        }
        pendingEnding = .disconnect
    }

    /// How ending this session is spelled: Demo Mode is **left**, the user's own
    /// keyboard is **disconnected**.
    ///
    /// The verb is not one word for both, and not a view's choice: a synthetic device
    /// is not connected hardware, and v1 taught Demo Mode users that its banner's way
    /// out is *Leave Demo Mode*. The confirm's title and its Save / Discard buttons
    /// are built from this, so the question and its answers cannot disagree.
    var endingVerb: String { isDemo ? "Leave" : "Disconnect" }

    /// What the control that ends this session is called — the toolbar button's label
    /// and the app menu's item, both read from here so the two ways out are one word.
    var disconnectTitle: String { isDemo ? "Leave Demo Mode" : "Disconnect" }

    /// macOS asked whether Tempered may quit.
    ///
    /// - Returns: `true` when the app may terminate now — nothing is connected, or
    ///   nothing is unsaved — and `false` when the question cannot be answered yet.
    ///   In the second case the warning is raised on screen and `reply` is called
    ///   with the answer once the user has chosen, because AppKit is holding the
    ///   termination open (`.terminateLater`).
    ///
    /// The decision is the session's, not the delegate's: only the session knows
    /// what the keyboard announced, and a delegate that decided for itself would be
    /// a second source of truth about whether work would be lost.
    func requestQuit(_ reply: @escaping @MainActor (Bool) -> Void) -> Bool {
        guard isConnected, !unsavedChanges.isClean else { return true }
        pendingEnding = .quit
        quitDecision = reply
        return false
    }

    /// Answers the pending quit or disconnect with what the user chose.
    ///
    /// A save or discard that did **not** land keeps the session open and shows
    /// why: ending anyway would lose exactly the work the user asked to keep, and a
    /// quit that proceeded on a failed save would be the app discarding edits on the
    /// user's behalf.
    func resolveEnding(_ resolution: EndingResolution) async {
        guard let ending = pendingEnding else { return }

        switch resolution {
        case .cancel:
            pendingEnding = nil
            let reply = quitDecision
            quitDecision = nil
            reply?(false)

        case .save:
            await saveUnsavedChanges()
            guard unsavedChanges.failure == nil else { return }
            finish(ending)

        case .discard:
            await discardUnsavedChanges()
            guard unsavedChanges.failure == nil else { return }
            finish(ending)
        }
    }

    /// Ends the session the way the pending question asked: leaving for a
    /// disconnect, and releasing AppKit for a quit.
    private func finish(_ ending: EndingRequest) {
        pendingEnding = nil
        switch ending {
        case .disconnect:
            leave()
        case .quit:
            let reply = quitDecision
            quitDecision = nil
            reply?(true)
        }
    }
}
