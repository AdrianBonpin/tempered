import Foundation

/// What the Keyboard Test says and draws, as one value built from `KeyTestState` and
/// the keymap.
///
/// The surface has exactly one job and one honesty rule: whatever is happening, say it.
/// A blank canvas is never an answer, so every state of the machine — checking consent,
/// needing consent, refused consent, no HID interface, two candidates, seized, failed,
/// observing — has a headline and a reason, and the observing state additionally has the glow.
///
/// How *much* of it is on screen at once is the chrome's business (`KeyTestChrome`): the header
/// says the state in a headline and two pills, the footer says only what changed, and the prose
/// that explains the limits is one click away in **About this test** — where it is still whole.
struct KeyTestPresentation: Equatable, Sendable {
    /// Where the test is. The raw value is also the accessibility identifier, so a
    /// screenshot or a UI tree says which state was drawn.
    enum Stage: String, Equatable, Sendable {
        /// The pre-flight has not answered yet.
        case checkingConsent

        /// Input Monitoring has to be asked for, or turned on in System Settings.
        case needsConsent

        /// Consent is granted; the registry is being read.
        case scoping

        /// The port's USB identity is unknown, so nothing can be joined.
        case cannotIdentifyPort

        /// The device publishes no HID interface.
        case noHIDInterface

        /// This Mac publishes no Bluetooth HID keyboard node for the keyboard: it is paired
        /// elsewhere, switched to another host, or not paired here.
        case noBluetoothHIDNode

        /// Several interfaces match; the person confirms by pressing a key.
        case needsConfirmation

        /// Another app holds the device exclusively.
        case seized

        /// The open was refused for want of permission, whatever the pre-flight said.
        case notPermitted

        /// The open failed for a reason of its own.
        case captureFailed

        /// Observing: the glow is live.
        case observing
    }

    /// The stage, for tests and for the accessibility identifier.
    let stage: Stage

    /// The header's headline. It is the state in a few words, and the header is never without
    /// one: a state that said nothing would be indistinguishable from a broken surface.
    let headline: String

    /// The reason, in full.
    ///
    /// The pane shows it on the header's note line (two lines, truncated at the column's width)
    /// whenever the state is one a person has to understand to act — consent, a seized device, a
    /// platform failure, a keyboard with no HID node, a keymap still loading — and it is the
    /// header's spoken value in every state. In **About this test** it is the situation's
    /// paragraph, whole and untruncated (`KeyTestPresentation.about(keymapFailure:)`).
    let detail: String

    /// The consent plan, when this stage is about consent.
    let consent: InputMonitoringConsent?

    /// The button this stage offers, when it offers one.
    let action: KeyTestAction?

    /// The OS's own code, as technical micro copy, when a failure carries one.
    let code: String?

    /// The live observation, when something is being watched.
    let observation: KeyTestObservation?

    /// What capture is doing and offers (ADR 0007): the header's pill and control, and the copy
    /// **About this test** shows. Present in every state, because the header is a fixed region of
    /// the surface — a state that appeared only while capturing would move the canvas under the
    /// person the moment they turned it on.
    let capture: KeyTestCaptureSurface

    /// What the canvas and the layer strip draw, whenever the keymap has been read — even when
    /// nothing is being watched, in which case it is drawn unlit. `nil` only when there is no
    /// keymap either, because then there is genuinely nothing to draw.
    let canvas: KeyTestCanvas?

    /// The card, with the two pieces of copy and everything a stage does not have defaulted
    /// away.
    ///
    /// Most stages are a headline and a paragraph and nothing else, so the initialiser
    /// defaults `consent`, `action`, `code`, `observation`, `canvas` and `capture` to `nil` or
    /// to the machine's resting state: `nil` is said once here instead of at every call site
    /// that has none of them. A stage that has one of them still passes it by name, and
    /// nothing at a call site has to spell out an absence.
    init(
        stage: Stage,
        headline: String,
        detail: String,
        consent: InputMonitoringConsent? = nil,
        action: KeyTestAction? = nil,
        code: String? = nil,
        observation: KeyTestObservation? = nil,
        canvas: KeyTestCanvas? = nil,
        capture: KeyTestCaptureSurface = KeyTestCaptureSurface.make(
            machine: KeyTestCaptureMachine(),
            deviceName: nil
        )
    ) {
        self.stage = stage
        self.headline = headline
        self.detail = detail
        self.consent = consent
        self.action = action
        self.code = code
        self.observation = observation
        self.canvas = canvas
        self.capture = capture
    }

    /// The same card with the canvas the keymap supplies and the capture bar the machine
    /// supplies. Used by `KeyTestReporter.present`, which decides the card's words first and
    /// then attaches what there is to draw.
    func with(canvas: KeyTestCanvas?, capture: KeyTestCaptureSurface? = nil) -> KeyTestPresentation {
        KeyTestPresentation(
            stage: stage,
            headline: headline,
            detail: detail,
            consent: consent,
            action: action,
            code: code,
            observation: observation,
            canvas: canvas,
            capture: capture ?? self.capture
        )
    }

    /// The stage as an accessibility identifier: `keytest.stage.observing`.
    var accessibilityIdentifier: String { "keytest.stage.\(stage.rawValue)" }

    /// What VoiceOver reads for the header: the state, then the whole reason.
    var accessibilityValue: String { "\(headline). \(detail)" }

    /// Whether the surface is watching anything.
    var isObserving: Bool { stage == .observing }
}

/// The one thing a stage's card offers, when it offers anything.
///
/// A button rather than a URL string so the view cannot invent an action the stage did
/// not ask for: requesting consent and opening System Settings are the only two things a
/// consent refusal can be answered with, and they are different one-shot requests.
enum KeyTestAction: Equatable, Sendable {
    /// Ask macOS for Input Monitoring. Only ever offered by the consent stage, because
    /// that is the only moment consent is in context.
    case requestConsent

    /// Open System Settings' Input Monitoring pane, named in the copy beside it.
    case openSettings

    /// The button's label — the action, so VoiceOver reads what a click will do.
    var label: String {
        switch self {
        case .requestConsent: "Allow Input Monitoring"
        case .openSettings: "Open System Settings"
        }
    }
}

/// What the canvas shows while it is observing: the layer, the glow, and the limits.
struct KeyTestObservation: Equatable, Sendable {
    /// The layer drawn, with the inference that chose it.
    let layer: KeyTestLayerView

    /// One entry per pressed usage a key produces, in press order.
    let glows: [KeyTestGlow]

    /// Usages that are down and that no key in this keymap produces — another keyboard,
    /// a mouse button, a key whose binding emits nothing.
    let unresolved: [KeyTestUsage]

    /// The positions on the **drawn layer** that glow, in position order. This is what
    /// the canvas paints.
    let glowingPositions: [Int]

    /// The layer chips, in the keyboard's order.
    let layers: [LayerChip]

    /// The shared-binding sentences: every glow that hit more than one key names them.
    let ambiguityNotes: [String]

    /// The unobservable bindings on the drawn layer, named.
    let unobservable: KeyTestUnobservable

    /// Why the drawn layer could not be kept (several layers would explain the press).
    let ambiguityNote: String?

    /// The convention this reading names a modifier in — the session's own, carried from the
    /// document so `unresolved`'s usages are spelled the way every other surface spells them.
    let display: ModifierDisplay

    /// One layer in the strip: its name, and whether it is the one drawn.
    struct LayerChip: Equatable, Sendable, Identifiable {
        let layerID: UInt32
        let name: String
        let isDrawn: Bool
        let isInferred: Bool
        var id: UInt32 { layerID }

        /// `NAV — inferred, shown`, or `KEY`.
        var label: String {
            var parts = [name]
            if isInferred { parts.append("inferred") }
            if isDrawn { parts.append("shown") }
            return parts.joined(separator: ", ")
        }
    }

    /// What VoiceOver reads for the canvas: the layer (saying inferred), then every
    /// glow, then what is unobservable.
    var accessibilityValue: String {
        var parts = [layer.accessibilityValue]
        if !glows.isEmpty {
            parts.append(glows.map(\.sentence).joined(separator: " "))
        }
        if let ambiguityNote {
            parts.append(ambiguityNote)
        }
        if !unresolved.isEmpty {
            let names = unresolved.map { $0.name(display) }
            parts.append("\(Self.list(names)) \(names.count == 1 ? "is" : "are") not bound on this keymap.")
        }
        // The rule and this layer's own hidden keys, not only the keys: the surface's footer
        // carries a count now, so the reading a screen reader hears has to be the one that
        // explains the count. Nothing about what the test cannot see lives only in the popover.
        parts.append(unobservable.accessibilityValue(includeStanding: true))
        return parts.joined(separator: " ")
    }

    /// The sentence posted as an announcement when a press resolves, or `nil` when
    /// nothing new was recognised — a HID report repeats while a key is held, and
    /// announcing the same key twice a second is noise rather than feedback.
    func announcement(for usage: KeyTestUsage) -> String? {
        guard let glow = glows.first(where: { $0.usage == usage }) else { return nil }
        var spoken = glow.sentence
        if glow.isAmbiguous {
            spoken += " Both glow: two keys produce it."
        }
        return spoken
    }

    /// `a`, `a and b`, `a, b and c`.
    private static func list(_ items: [String]) -> String {
        guard let last = items.last else { return "" }
        guard items.count > 1 else { return last }
        return items.dropLast().joined(separator: ", ") + " and " + last
    }
}

/// What the canvas and the layer strip draw: the layer, the chips, the unobservable bindings
/// named — and, **only while something is being observed**, the glow.
///
/// A canvas is not an observation. A keymap can be read while nothing is being watched —
/// consent has not been granted, this Mac publishes no Bluetooth HID node, a candidate set is
/// waiting for its confirming press, a locked session's keymap read was refused — and the
/// surface draws that keymap **unlit** rather than blank. A pane that shows nothing while the
/// card explains why is indistinguishable from one that is broken, which is the failure the
/// view's own doc comment warns about. Drawing it is honest as long as nothing is claimed:
/// `observation` is `nil`, so no key glows, no layer is inferred, and no "held open by"
/// sentence is invented from a keymap nobody is watching. The status card still says why.
struct KeyTestCanvas: Equatable, Sendable {
    /// The layer drawn.
    let layer: KeyTestLayerView

    /// The layer chips, in the keyboard's order.
    let layers: [KeyTestObservation.LayerChip]

    /// The unobservable bindings on the drawn layer, named.
    let unobservable: KeyTestUnobservable

    /// The live reading. `nil` means nothing is being watched: the canvas is drawn unlit.
    let observation: KeyTestObservation?

    /// The canvas for a live observation: the layer and chips are the observation's own, so the
    /// strip, the canvas and the spoken reading cannot disagree.
    init(observation: KeyTestObservation) {
        layer = observation.layer
        layers = observation.layers
        unobservable = observation.unobservable
        self.observation = observation
    }

    /// The canvas for a keymap with nothing being watched: one layer, no glow.
    init(
        layer: KeyTestLayerView,
        layers: [KeyTestObservation.LayerChip],
        unobservable: KeyTestUnobservable
    ) {
        self.layer = layer
        self.layers = layers
        self.unobservable = unobservable
        observation = nil
    }

    /// Whether a live observation is lighting this canvas.
    var isLit: Bool { observation != nil }

    /// The positions on the drawn layer that glow — none while nothing is being watched.
    var glowingPositions: [Int] { observation?.glowingPositions ?? [] }

    /// One entry per pressed usage a key produces — none while nothing is being watched.
    var glows: [KeyTestGlow] { observation?.glows ?? [] }

    /// Why the drawn layer could not be kept (several layers would explain the press).
    var ambiguityNote: String? { observation?.ambiguityNote }

    /// The shared-binding sentences: every glow that hit more than one key names them.
    var ambiguityNotes: [String] { observation?.ambiguityNotes ?? [] }

    /// What VoiceOver reads for the canvas. A live canvas reads the observation's own sentence;
    /// an unlit one says that nothing is being watched, so the absence of a glow is never read
    /// as a keymap with nothing bound. Both end with the unobservable rule and this layer's own
    /// hidden keys, because the footer that used to print the rule now prints a count.
    var accessibilityValue: String {
        guard let observation else {
            var parts = [layer.accessibilityValue, "Nothing is being watched, so no key is lit."]
            parts.append(unobservable.accessibilityValue(includeStanding: true))
            return parts.joined(separator: " ")
        }
        return observation.accessibilityValue
    }
}

/// Builds the presentation from the state and the keymap — the one place the surface's
/// words are decided, so a unit test can read exactly what a person will.
enum KeyTestReporter {
    /// The presentation for this state.
    ///
    /// `index` is the keymap, classified; it is `nil` while the keymap is still loading,
    /// which is also a state worth saying (the glow has nothing to glow).
    ///
    /// The card's words are decided first (`card(state:index:display:)`), then the canvas the
    /// keymap supplies is attached: a live observation while one is running, and otherwise the
    /// keymap drawn unlit so a degraded state still shows what it has instead of a blank pane.
    static func present(
        state: KeyTestState,
        index: KeyTestBindingIndex?,
        display: ModifierDisplay = .appDefault
    ) -> KeyTestPresentation {
        let presentation = card(state: state, index: index, display: display)
        let capture = KeyTestCaptureSurface.make(
            machine: state.captureMode,
            deviceName: state.offer.device?.name
        )
        guard let canvas = canvas(for: presentation, state: state, index: index) else {
            return presentation.with(canvas: nil, capture: capture)
        }
        return presentation.with(canvas: canvas, capture: capture)
    }

    /// The canvas a keymap supplies, whatever the card says — plus the live observation's glow
    /// when there is one.
    ///
    /// Two honest cases, and one that draws nothing:
    ///
    /// - **observing**: the canvas *is* the observation, so the strip, the glow and the spoken
    ///   reading all come from one value;
    /// - **a keymap read while nothing is watched**: the layer the person pinned, or the
    ///   keymap's own first — the same layer `KeyTestLayerChoice` draws with no press — with
    ///   nothing lit and nothing inferred;
    /// - **no keymap**: `nil`, because a locked or refused read genuinely leaves nothing to draw
    ///   and the card already says why. The view keeps its old behaviour for that case.
    private static func canvas(
        for presentation: KeyTestPresentation,
        state: KeyTestState,
        index: KeyTestBindingIndex?
    ) -> KeyTestCanvas? {
        guard let index else { return nil }
        if let observation = presentation.observation {
            return KeyTestCanvas(observation: observation)
        }

        let pinned = state.pinnedLayerID.flatMap { index.layerIDs.contains($0) ? $0 : nil }
        guard let layerID = pinned ?? index.layerIDs.first else { return nil }

        let layer = KeyTestLayerView(
            layerID: layerID,
            layerName: index.layerName(layerID),
            isInferred: false,
            reason: nil
        )
        let layers = index.layerIDs.map { id in
            KeyTestObservation.LayerChip(
                layerID: id,
                name: index.layerName(id),
                isDrawn: id == layerID,
                isInferred: false
            )
        }
        return KeyTestCanvas(
            layer: layer,
            layers: layers,
            unobservable: index.unobservable(onLayer: layerID)
        )
    }

    /// The card's words for this state — the presentation without a canvas, which
    /// `present(state:index:display:)` attaches.
    private static func card(
        state: KeyTestState,
        index: KeyTestBindingIndex?,
        display: ModifierDisplay = .appDefault
    ) -> KeyTestPresentation {
        let deviceName = state.offer.device?.name

        // 1. The permission. Nothing below can be true before it is granted.
        guard state.hasCheckedAccess else {
            return KeyTestPresentation(
                stage: .checkingConsent,
                headline: "Checking Input Monitoring",
                detail: "Tempered is asking macOS whether it may watch this keyboard's keystrokes. Nothing is captured until you allow it."
            )
        }
        if !state.access.allowsObservation {
            let consent = state.consent
            return KeyTestPresentation(
                stage: .needsConsent,
                headline: consent.headline,
                detail: consent.detail,
                consent: consent,
                action: consent.needsSettings ? .openSettings : .requestConsent
            )
        }

        // 2. The scope. Which HID interface is this keyboard?
        guard state.hasListedInterfaces else {
            return KeyTestPresentation(
                stage: .scoping,
                headline: "Looking for this keyboard's HID interface",
                detail: "Tempered is reading macOS's HID device list to find the interface that belongs to \(deviceName ?? "this keyboard")."
            )
        }
        switch state.scoping {
        case .cannotIdentifyPort:
            return KeyTestPresentation(
                stage: .cannotIdentifyPort,
                headline: "This port does not say which USB device it is",
                detail: """
                Tempered scopes the test by joining the serial port's USB device to its HID interface, and this \
                port reported no USB location or vendor/product ids to join on. Nothing is watched rather than \
                watching the wrong keyboard. Unplug and reconnect the cable, then open the test again.
                """
            )

        case .noInterface:
            return KeyTestPresentation(
                stage: .noHIDInterface,
                headline: "\(deviceName ?? "This keyboard") publishes no HID interface",
                detail: """
                The USB device behind this port has no HID interface, so macOS never receives its keystrokes \
                and the test has nothing to observe. That is a fact about the keyboard's USB configuration, \
                not about Tempered, and editing the keymap still works.
                """
            )

        case .noBluetoothInterface:
            return KeyTestPresentation(
                stage: .noBluetoothHIDNode,
                headline: "\(deviceName ?? "This keyboard") is not sending keystrokes to this Mac",
                detail: """
                macOS publishes a HID device for a Bluetooth keyboard only while this Mac is using it for typing. \
                Tempered reached \(deviceName ?? "the keyboard") through its Studio service, so editing still works \
                — but this Mac sees no Bluetooth HID keyboard, which means it is paired with another Mac, switched \
                to another host, or not paired here. Pair it with this Mac in System Settings › Bluetooth, or test \
                it over a USB cable.
                """
            )

        case .needsConfirmation(let candidates):
            // A candidate set can fail to open exactly as a scoped set can, and the failure is
            // the honest answer: a "press a key" card over an interface another app holds would
            // wait forever for a press that cannot arrive.
            if let failure = captureFailure(
                capture: state.capture,
                deviceName: deviceName,
                interfaces: candidates,
                join: state.offer.device?.join
            ) {
                return failure
            }
            return confirmationCard(
                candidates: candidates,
                deviceName: deviceName,
                join: state.offer.device?.join
            )

        case .scoped(let interfaces):
            // 3. The capture.
            if let failure = captureFailure(
                capture: state.capture,
                deviceName: deviceName,
                interfaces: interfaces,
                join: state.offer.device?.join
            ) {
                return failure
            }
            guard case .observing(let count) = state.capture else {
                return KeyTestPresentation(
                    stage: .scoping,
                    headline: "Starting the observation",
                    detail: "Tempered found \(Self.describe(interfaces)) for \(deviceName ?? "this keyboard") and is opening it observer-only — the keyboard is never seized, so nothing else on this Mac stops working."
                )
            }
            // 4. What is pressed.
            return observing(
                state: state,
                index: index,
                interfaceCount: count,
                deviceName: deviceName,
                display: display
            )
        }
    }

    /// The confirm-by-press card, in the words the join can justify.
    ///
    /// The two candidates are different kinds of uncertainty and must not share one sentence:
    /// a USB device narrowed by vendor/product ids has *lookalikes* to tell apart, while a
    /// Bluetooth keyboard has no mapping at all that Tempered can verify — the press is the
    /// only evidence that the node belongs to the peripheral in front of the person.
    private static func confirmationCard(
        candidates: [HIDDeviceDescription],
        deviceName: String?,
        join: HIDJoin?
    ) -> KeyTestPresentation {
        if join == .bluetooth {
            let count = candidates.count == 1
                ? "1 Bluetooth HID keyboard"
                : "\(candidates.count) Bluetooth HID keyboards"
            return KeyTestPresentation(
                stage: .needsConfirmation,
                headline: "Press a key to confirm the keyboard",
                detail: """
                macOS publishes \(count) here, and nothing in the registry says which one is \
                \(deviceName ?? "the keyboard you are editing"): the peripheral-to-node mapping is not something \
                Tempered can verify. Press a key on the keyboard you are editing — the first one that reports a \
                keystroke is the keyboard the test will follow, and the others are left alone.
                """
            )
        }

        return KeyTestPresentation(
            stage: .needsConfirmation,
            headline: "Press a key to confirm the keyboard",
            detail: """
            \(candidates.count) HID interfaces report this keyboard's vendor and product ids, and this \
            port reports no USB location to tell them apart. Press a key on the keyboard you are editing: \
            the first interface that reports a keystroke is the one the test will follow.
            """
        )
    }

    /// The three ways an open can fail, in words — one helper because they mean the same
    /// thing whether the interfaces were joined exactly or were candidates awaiting a
    /// confirmation.
    private static func captureFailure(
        capture: KeyTestCaptureState,
        deviceName: String?,
        interfaces: [HIDDeviceDescription],
        join: HIDJoin?
    ) -> KeyTestPresentation? {
        switch capture {
        case .seized:
            return KeyTestPresentation(
                stage: .seized,
                headline: "Another app has taken control of \(deviceName ?? "this keyboard")",
                detail: """
                macOS returned kIOReturnExclusiveAccess when Tempered asked to observe the keyboard's HID \
                interface: another app has opened it exclusively — a remapper such as Karabiner-Elements, \
                a keyboard utility, or a virtual machine capturing the keyboard's input. Quit that app, then open \
                the test again. Tempered never seizes the device, so it cannot take it back for you.
                """,
                code: HIDOpenOutcome.describe(code: HIDOpenOutcome.exclusiveAccess)
            )

        case .notPermitted:
            return KeyTestPresentation(
                stage: .notPermitted,
                headline: "macOS refused to let Tempered watch this keyboard",
                detail: """
                The pre-flight said Input Monitoring was allowed, but opening the interface returned \
                kIOReturnNotPermitted. Check that Tempered is switched on in \(InputMonitoringConsent.settingsPath), \
                then open the test again — macOS applies a change on the next launch of the app.
                """,
                action: .openSettings,
                code: HIDOpenOutcome.describe(code: HIDOpenOutcome.notPermittedCode)
            )

        case .failed(let code):
            let retry = join == .bluetooth
                ? "Reconnecting the Bluetooth link and opening the test again is worth one try"
                : "Reconnecting the cable and opening the test again is worth one try"
            return KeyTestPresentation(
                stage: .captureFailed,
                headline: "The observation could not start",
                detail: """
                Tempered found \(describe(interfaces)) but could not open it. Nothing is being watched, so \
                nothing on this screen would glow. \(retry); the code below is what macOS said.
                """,
                code: code
            )

        case .idle, .starting, .observing:
            return nil
        }
    }

    /// The observing stage: the layer, the glow, and the limits — in that order.
    private static func observing(
        state: KeyTestState,
        index: KeyTestBindingIndex?,
        interfaceCount: Int,
        deviceName: String?,
        display: ModifierDisplay
    ) -> KeyTestPresentation {
        guard let index else {
            return KeyTestPresentation(
                stage: .observing,
                headline: "Watching \(deviceName ?? "the keyboard")",
                detail: "Keystrokes are being observed. The keymap is still loading, so there is nothing to light up yet."
            )
        }

        let choice = KeyTestLayerChoice.resolve(
            pressed: state.pressed,
            index: index,
            pinned: state.pinnedLayerID,
            display: display
        )
        let resolved = state.pressed.compactMap { KeyTestGlow.resolve($0, in: index, display: display) }
        let unresolved = state.pressed.filter { KeyTestGlow.resolve($0, in: index, display: display) == nil }
        let glowingPositions = resolved
            .flatMap { glow in glow.hits.filter { $0.layerID == choice.view.layerID }.map(\.position) }
            .sorted()
        let layers = index.layerIDs.map { layerID in
            KeyTestObservation.LayerChip(
                layerID: layerID,
                name: index.layerName(layerID),
                isDrawn: layerID == choice.view.layerID,
                isInferred: layerID == choice.view.layerID && choice.view.isInferred
            )
        }

        var detail = "Observing \(interfaceCount == 1 ? "1 HID interface" : "\(interfaceCount) HID interfaces")"
        detail += " of \(deviceName ?? "this keyboard"), observer-only. "
        detail += "The layer is shown by inference, because the Studio protocol cannot report which layer is on."
        if state.pressed.isEmpty {
            detail += " Press a key to light up the keycap it is bound to."
        }

        let observation = KeyTestObservation(
            layer: choice.view,
            glows: resolved,
            unresolved: unresolved,
            glowingPositions: glowingPositions,
            layers: layers,
            ambiguityNotes: resolved.compactMap(\.ambiguitySentence),
            unobservable: index.unobservable(onLayer: choice.view.layerID),
            ambiguityNote: choice.ambiguityNote,
            display: display
        )

        return KeyTestPresentation(
            stage: .observing,
            headline: "Watching \(deviceName ?? "the keyboard")",
            detail: detail,
            observation: observation
        )
    }

    /// `1 HID interface`, `2 HID interfaces (Keyboard, Consumer Control)`.
    private static func describe(_ interfaces: [HIDDeviceDescription]) -> String {
        let count = interfaces.count == 1 ? "1 HID interface" : "\(interfaces.count) HID interfaces"
        guard interfaces.count > 1 else { return count }
        let names = interfaces.map { $0.carriesKeyEvents ? "keyboard" : "other" }
        let unique = names.reduce(into: [String]()) { result, name in
            if !result.contains(name) { result.append(name) }
        }
        return "\(count) (\(unique.joined(separator: ", ")))"
    }
}
