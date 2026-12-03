import Foundation

/// The Keyboard Test's **chrome**, as values: the pills beside the headline, the one clause that
/// stays visible while capture is on, the single line of dynamic facts under the canvas, and the
/// prose behind the ⓘ.
///
/// ## Why this file exists
///
/// The owner's complaint, looking at the live page: *"there's too much words and shit on the
/// screen now"*. Above and below the canvas there were six blocks of prose — the route subtitle,
/// a status card with a headline and a two-line paragraph, a capture card with a headline and two
/// more lines, and two footer paragraphs — and the canvas, the only reason anyone opens the page,
/// got the remainder.
///
/// The answer is not to delete a fact, because every one of those sentences is load-bearing
/// (ADR 0004, ADR 0007): they say the layer is inferred rather than read, that `&trans`/`&none`/a
/// layer key emit nothing observable, that capture holds keys back from *every* keyboard while it
/// is on, and what releases it. The answer is to **compress the chrome and keep every honest fact
/// one click away**: the header says the state in a headline and two pills, the footer says only
/// what changed, and **About this test** carries the sentences in full.
///
/// ## Why they are values
///
/// For the same reason every other decision on this surface is (`KeyTestPresentation`,
/// `KeyTestCaptureSurface`): a unit test reads exactly the words a person will, and the caveats
/// that must not be dropped are asserted **as sentences** (`KeyTestChromeTests`) rather than
/// trusted to a comment in a view. The one thing a value cannot carry is the popover itself, and
/// that is a fixed frame around these sections.
extension KeyTestPresentation {
    // MARK: - The pills

    /// The two state pills beside the headline: which layer is drawn, and what capture is doing.
    ///
    /// They are capsules rather than sentences — the owner's complaint was a paragraph where a
    /// state belonged — but each one carries the sentence it stands for as its spoken value, so
    /// nothing a pill abbreviates is lost to VoiceOver.
    var pills: [KeyTestPill] {
        var pills: [KeyTestPill] = []
        if let canvas {
            pills.append(
                KeyTestPill(
                    identifier: "keytest.layers.pill",
                    text: canvas.layer.isInferred ? "Inferred layers" : "\(canvas.layer.layerName) layer",
                    tone: canvas.layer.isInferred ? .accent : .neutral,
                    // The whole inference: which layer, that it is inferred, and the press that
                    // forced it. The strip below says the same thing in a badge; this says it in
                    // words, so it survives the badge's abbreviation.
                    spoken: canvas.layer.accessibilityValue,
                    help: canvas.layer.reason
                )
            )
        }
        pills.append(
            KeyTestPill(
                identifier: "keytest.capture",
                text: capture.statusLabel,
                tone: capture.isCapturing || capture.needsConsent ? .accent : .neutral,
                // The capture scope and its escape, spoken at the pill: a person must never have
                // to open the popover to learn that capture is global while it is on.
                spoken: "Capture. \(capture.headline). \(capture.scope)",
                help: capture.headline
            )
        )
        return pills
    }

    // MARK: - The one clause that stays visible while keys are held back

    /// What the header still says in words while capture is on: the escape that needs no click.
    ///
    /// `nil` in every other state — the `Capturing` pill is the state, and this is the one clause
    /// worth a few characters beside it. It is deliberately a clause and not the paragraph the
    /// surface used to carry: the whole sentence is in `capture.scope`, one click away, and in the
    /// pill's spoken value.
    var captureClause: String? {
        capture.isCapturing ? "\(KeyTestCaptureChord.display) releases" : nil
    }

    // MARK: - The header's note line

    /// The reason the header still says on screen, or `nil` when there is nothing wrong to say.
    ///
    /// Every stage that is *not* watching a keymap it can draw keeps its reason on the surface:
    /// a consent state, a seized device, a platform failure, a keyboard with no HID node, and the
    /// observing state whose keymap has not loaded yet all explain a canvas that is unlit or
    /// absent. That explanation is the difference between a test that is waiting and a test that
    /// is broken, so it never moves behind the ⓘ — it is two lines here and in full there.
    ///
    /// While the test *is* watching a keymap, this is `nil`: the pills say what is on, the glow
    /// says what is happening, and the prose about inference is in **About this test**.
    var headerNote: String? {
        stage == .observing && canvas != nil ? nil : detail
    }

    // MARK: - The footer's dynamic facts

    /// The one line under the canvas: what changed with the presses and the layer, or `nil` when
    /// nothing did.
    ///
    /// `nil` is the ordinary way out — a layer that hides no key and a press no two keys share
    /// needs no footnote, and the surface says nothing rather than something reassuring. The pane
    /// still reserves the strip's height whenever a canvas is drawn, so the first shared-binding
    /// note cannot move the keyboard under the person who caused it (`KeyboardTestLayout`).
    var footer: KeyTestFooter? {
        guard let canvas else { return nil }
        let notes = canvas.ambiguityNotes
        let hidden = canvas.unobservable.positions.count
        let footer = KeyTestFooter(
            sharedBindings: notes.isEmpty ? nil : Self.sharedBindings(notes.count),
            unobservable: hidden == 0 ? nil : Self.unobservable(hidden),
            // The sentences the counts stand for, spoken beside them: which keys share a binding,
            // and which keys on this layer the test cannot see.
            spoken: notes.joined(separator: " ")
        )
        return footer.isEmpty ? nil : footer
    }

    /// `1 key shares a binding`, `3 keys share bindings`.
    private static func sharedBindings(_ count: Int) -> String {
        count == 1 ? "1 key shares a binding" : "\(count) keys share bindings"
    }

    /// `1 unobservable key`, `14 unobservable keys`.
    private static func unobservable(_ count: Int) -> String {
        count == 1 ? "1 unobservable key" : "\(count) unobservable keys"
    }

    // MARK: - About this test

    /// The prose behind the ⓘ, in the sections the popover draws.
    ///
    /// Nothing the surface used to print is dropped: the situation's own paragraph (the
    /// observation, the consent, the platform's reason), the layer's inference, the rule about
    /// `&trans`/`&none`/layer keys with this layer's own hidden keys named, the capture scope and
    /// its escape, the sentences behind the shared-binding count, and a keymap that could not be
    /// read. The route's developer-facing line — `IOHIDManager · observer only` — is the header
    /// that used to sit above every route, moved here because it is for the person who wonders
    /// what this reads, not for the person pressing a key.
    ///
    /// - Parameter keymapFailure: why the keymap could not be read, when it could not. It is the
    ///   pane's own value (the model reports it beside the document), so it is passed in rather
    ///   than stored on the presentation.
    func about(keymapFailure: String? = nil) -> KeyTestAbout {
        var sections: [KeyTestAbout.Section] = [
            KeyTestAbout.Section(id: "keytest.about.situation", title: situationTitle, prose: detail)
        ]

        if let canvas {
            // The inference first, then capture, then what cannot be seen: capture is the one
            // limit with a risk attached to it, so it sits above the long rule rather than below
            // a list of key positions a person has to scroll past to reach it.
            if let reason = canvas.layer.reason, !reason.isEmpty {
                sections.append(
                    KeyTestAbout.Section(id: "keytest.about.layer", title: "The layer shown", prose: reason)
                )
            }
            if let note = canvas.ambiguityNote, !note.isEmpty {
                // Several layers would explain the press, so the pinned one stayed and the surface
                // names them. This was the footer's first line; the footer has a count now.
                sections.append(
                    KeyTestAbout.Section(id: "keytest.ambiguity", title: "Why this layer", prose: note)
                )
            }
        }

        sections.append(
            KeyTestAbout.Section(id: "keytest.capture.detail", title: "Capture", prose: capture.detail)
        )
        // The limit that is true in every state, naming the keyboard being tested by name and
        // naming the chord: its own paragraph, because it is the one caption a person must be able
        // to read without turning capture on — and the one the pill speaks.
        sections.append(
            KeyTestAbout.Section(id: "keytest.capture.standing", title: "While capture is on", prose: capture.scope)
        )

        // The rule about `&trans`, `&none` and layer keys, and this layer's own keys named. The
        // footer carries the count of them; this is the sentence the count stands for.
        var limits = KeyTestUnobservable.standing
        if let summary = canvas?.unobservable.summary {
            limits += " " + summary
        }
        sections.append(
            KeyTestAbout.Section(id: "keytest.unobservable.standing", title: "What the test cannot see", prose: limits)
        )

        if let canvas, !canvas.ambiguityNotes.isEmpty {
            // The sentences behind the footer's shared-binding count: which keys glow together,
            // and why the test cannot say which layer is on.
            sections.append(
                KeyTestAbout.Section(
                    id: "keytest.shared-binding",
                    title: "Keys that share a binding",
                    prose: canvas.ambiguityNotes.joined(separator: " ")
                )
            )
        }

        if let keymapFailure {
            sections.append(
                KeyTestAbout.Section(id: "keytest.keymap.failed", title: "Your keymap", prose: keymapFailure)
            )
        }

        return KeyTestAbout(sections: sections)
    }

    /// The title of the situation's section: what the paragraph under it is about.
    private var situationTitle: String {
        switch stage {
        case .observing, .scoping: "What is being watched"
        case .checkingConsent, .needsConsent: "Input Monitoring"
        case .needsConfirmation: "Which keyboard is being tested"
        case .cannotIdentifyPort, .noHIDInterface, .noBluetoothHIDNode, .seized, .notPermitted, .captureFailed:
            "What is happening"
        }
    }
}

/// One state pill beside the keyboard's name: two or three words, and the sentence behind them.
struct KeyTestPill: Equatable, Sendable, Identifiable {
    /// How much the pill wants to be noticed. Two tones, because the palette has one accent and
    /// no warning colour: `accent` is "look here" (an inference, capture running, a consent that
    /// is needed) and `neutral` is "nothing to do".
    enum Tone: String, Equatable, Sendable {
        case neutral
        case accent
    }

    /// The pill's element identifier.
    let identifier: String

    /// What it reads: `Inferred layers`, `Capture off`, `Capturing`.
    let text: String

    let tone: Tone

    /// What VoiceOver reads for it — the sentence the pill abbreviates.
    let spoken: String

    /// The pointer's tooltip, when there is more to say than fits.
    let help: String?

    var id: String { identifier }
}

/// The one line under the canvas: the dynamic facts, and the sentences they stand for.
struct KeyTestFooter: Equatable, Sendable {
    /// `3 keys share bindings`, or `nil` when no press resolved to more than one key.
    let sharedBindings: String?

    /// `14 unobservable keys`, or `nil` when this layer hides nothing from the test.
    let unobservable: String?

    /// The shared-binding sentences, joined — spoken beside the count so a screen reader hears
    /// which keys they are, not only how many.
    let spoken: String

    /// Whether there is nothing to say: the footer is then absent and the canvas has the space.
    var isEmpty: Bool { sharedBindings == nil && unobservable == nil }
}

/// **About this test**: the prose the surface used to print around the canvas, kept whole.
struct KeyTestAbout: Equatable, Sendable {
    /// One titled paragraph of the popover.
    struct Section: Equatable, Sendable, Identifiable {
        /// The paragraph's element identifier — the one the sentence had when it was drawn around
        /// the canvas, so a test that looked for a caveat still finds it here.
        let id: String

        /// The section's heading: `Capture`, `What the test cannot see`.
        let title: String

        /// The sentences, in full. Never a summary of a caveat.
        let prose: String
    }

    /// The popover's title, and the ⓘ button's label.
    static let title = "About this test"

    /// The route's developer-facing line, moved off the header by the density pass.
    ///
    /// The header above every route names the request that decides it; this route has none, and
    /// said so there (`IOHIDManager · observer only`). That is a fact for whoever wonders how the
    /// test reads a keyboard at all, so it belongs in the popover rather than above the canvas.
    static let route = "IOHIDManager · observer only"

    let sections: [Section]
}
