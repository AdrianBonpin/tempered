import SwiftUI

/// The **Keyboard Test**: the canvas, lit by the keys a person actually presses.
///
/// The surface is a status card and a canvas, and the card is never blank. Whatever is
/// happening — checking consent, needing it, refused, no HID interface, two candidates,
/// seized, failed, observing — the headline and the paragraph say which, because a test
/// that shows nothing is indistinguishable from a test that is broken.
///
/// The keymap is drawn whenever it has been read, **even when nothing is being observed**: it
/// is then unlit — no glow, no inferred layer, no "held open by" claim — and the card says
/// why. Only a keymap that could not be read at all (a locked session's refused read) leaves
/// the pane without one, because then there is genuinely nothing to draw.
///
/// Three limits are stated on the surface itself rather than left to be discovered
/// (ADR 0004: the honest degraded state, not a silent claim):
///
/// - the layer on screen is **inferred** from the presses, and labelled so — the protocol
///   carries no active-layer notification;
/// - `&trans`, `&none` and layer keys emit nothing a HID observer can see, named in the
///   footer with what each one does;
/// - two keys that share a binding both glow, and the shared-binding sentence says why.
///
/// It is drawn only where a session offers it (`KeyboardTestOffer`): absent in Demo Mode,
/// and offered over a cable and over Bluetooth — where the scoping it can prove differs, so
/// the card says how sure it is, which is why nothing here asks whether the session is a demo.
///
/// This type owns the model and the freshness of what the pane draws; the pane itself
/// (`KeyboardTestPane`) is a function of values, so the layout that this surface must never
/// break can be hosted and measured without a keyboard, a session or a window
/// (`KeyboardTestLayoutTests`).
struct KeyboardTestView: View {
    let session: EditorSession
    @Environment(\.temperTheme) private var theme

    /// The Settings pane's modifier convention, read from the window's root like every other
    /// surface that names a modifier: the keycaps this test lights and the sentences that say
    /// what was pressed must spell `⌘` (or `⊞`, or `LGUI`) the way the rest of the app does.
    @Environment(\.modifierDisplay) private var modifierDisplay

    @State private var model = KeyboardTestModel()

    var body: some View {
        // The pane's height is the split view's to give, and `BoundedHeight` is the box that
        // says so: nothing in the column below has to know that an unbounded proposal exists.
        KeyboardTestPane(
            presentation: model.presentation,
            document: model.loadedDocument,
            keymapFailure: model.keymapFailure,
            pinLayer: { model.pin(layerID: $0) },
            requestConsent: { model.requestConsent() },
            capture: model.capture,
            performCapture: { action in
                model.performCapture(
                    action,
                    windowIsFrontmost: NSApplication.shared.isActive,
                    openSettings: { NSWorkspace.shared.open($0) }
                )
            }
        )
        // Opening the surface is the one thing that may ask for Input Monitoring — not
        // the app's launch, not the session's start (spec: consent-first HID).
        .onAppear { model.open(offer: session.keyboardTestOffer) }
        // Closing it stops the observation and releases capture: nothing is watched, and no
        // keystroke is held back, while the person edits something else.
        .onDisappear { model.close() }
        // Capture is never on while another app is frontmost. App deactivation and the window
        // resigning key both end it; the re-check on activation is the silent pre-flight, so a
        // grant made in System Settings shows up without reopening the test.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            model.windowLostFocus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            model.windowLostFocus()
        }
        // A minimised or hidden window is not on screen to show what is being swallowed, so
        // capture ends there too — the same rule as focus loss, with the same release.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { _ in
            model.windowLostFocus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in
            model.stopCapture()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in
            model.windowLostFocus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshAccessibility()
        }
        // A tap must not be alive while the app is quitting, even though the process exit
        // would release it: release it first, so the fact is in our code and not in the OS.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            model.stopCapture()
        }
        // One read of the keymap per readable session, keyed on the session's own
        // generation so an unlock re-runs it (the keymap is a secured handler).
        .task(id: session.documentGeneration) {
            guard let client = session.studioClient else { return }
            await model.loadKeymap(using: client, modifierDisplay: modifierDisplay)
        }
        // The convention changing under an open test: the document is re-rendered from the
        // keymap in hand, never re-read (the canvas's own rule, and no Frame is spent).
        .onChange(of: modifierDisplay) { _, display in
            model.applyModifierDisplay(display)
        }
        // A press, said out loud. Keyed on a token so a HID report that repeats while a
        // key is held announces once.
        .onChange(of: model.announcementToken) { _, _ in
            guard !model.announcement.isEmpty else { return }
            AccessibilityNotification.Announcement(model.announcement).post()
        }
    }
}

/// The route's column, as a function of what it draws.
///
/// Every value here comes from the model, and the two things it does back — pin a layer, ask
/// for Input Monitoring — go out through closures, so the whole surface can be laid out from a
/// presentation a test built by hand.
///
/// ## The canvas never moves while a person watches it
///
/// The keymap is drawn fitted to the room the column gives it, so **any** change in the height
/// of the rows above or below re-fits it: the keyboard jumps and rescales under the pointer
/// while a person presses keys. Both variable regions are therefore reserved at a fixed height
/// rather than sized to their copy (`KeyboardTestLayout`):
///
/// - the **status card** keeps one height whatever its headline, paragraph or button says, so
///   watching, confirming and seized all hand the canvas the same room;
/// - the **footer** keeps one height whatever the number of shared-binding notes, with the
///   sentences scrolling inside it and a count beside them, so the notes are never silently
///   dropped and the standing rule stays visible without scrolling in the ordinary case.
struct KeyboardTestPane: View {
    let presentation: KeyTestPresentation
    let document: KeymapDocument?
    let keymapFailure: String?

    /// Show a layer, or return to the keymap's own first one (`nil`).
    let pinLayer: (UInt32?) -> Void

    /// Ask macOS for Input Monitoring — the model's call, offered by the consent card's button
    /// and by nothing else in the app.
    let requestConsent: () -> Void

    /// What the capture bar says and offers.
    ///
    /// Defaulted to the machine's resting state so the layout tests that host this pane can
    /// draw it without a model; the app always passes the model's current value.
    var capture: KeyTestCaptureSurface = KeyTestCaptureSurface.make(
        machine: KeyTestCaptureMachine(),
        deviceName: nil
    )

    /// Carries out the capture bar's one action. The view decides *who* may be asked; the
    /// model decides what that means.
    var performCapture: (KeyTestCaptureAction) -> Void = { _ in }

    /// Where the canvas's region was drawn, reported to the one caller that reads it.
    ///
    /// Nothing in the app wants the canvas's frame: the layout is the column's business, and
    /// the canvas paints whatever room it is given. `KeyboardTestLayoutTests` does want it — it
    /// is the value that moved when the footer grew — and a hosted SwiftUI view cannot be asked
    /// for one of its subregions. This is the seam that lets the real view be measured, the way
    /// `HIDObserverDriving` lets the real state machine be driven from a test.
    var onCanvasFrame: ((CGRect) -> Void)?

    /// How tall the footer's copy really is, inside the strip that reserves room for it — so a
    /// test can prove the ordinary case needs no scrolling, rather than only that the strip's
    /// height never changes. Also `nil` in the app, for the same reason.
    var onFooterContentHeight: ((CGFloat) -> Void)?

    @Environment(\.temperTheme) private var theme

    /// The narrowest this route is measured at. Below it the card's and the footer's
    /// sentences wrap so hard that the column's *minimum* height runs into thousands of
    /// points — and `NavigationSplitView` takes its detail column's minimum height as gospel,
    /// so a measurement at a hundred points wide inflates the window exactly as an unbounded
    /// height does. 360 is where the copy still reads a phrase to a line, and a keyboard
    /// canvas narrower than that is not worth drawing.
    private static let minimumWidth: Double = 360

    /// The coordinate space the canvas reports its frame in — the column `BoundedHeight`
    /// gives — so the measurement is the canvas's room in this route and not in a window that
    /// a test does not have.
    private static let paneSpace = "keytest.pane"

    var body: some View {
        BoundedHeight(minimumWidth: Self.minimumWidth) {
            VStack(alignment: .leading, spacing: 0) {
                statusCard(presentation)

                TemperRule()

                captureBar(presentation.capture)

                TemperRule()

                // The keymap is drawn whenever it was read — even while nothing is being
                // watched, unlit, with the card above saying why. A canvas-less pane under a
                // card that explains its own absence is the thing this surface must not be.
                if let document,
                   let canvas = presentation.canvas,
                   let layer = document.layer(id: canvas.layer.layerID) {
                    layerStrip(canvas: canvas)

                    TemperRule()

                    keymapCanvas(document: document, layer: layer, canvas: canvas)
                } else {
                    Spacer(minLength: 0)
                }

                TemperRule()

                footer(canvas: presentation.canvas)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .coordinateSpace(name: Self.paneSpace)
        }
        .background(theme.color(.canvas))
    }

    // MARK: - The status card

    /// The card, in a box whose height does not depend on what it says.
    ///
    /// The headline is a row of the card and the paragraph scrolls under it, so the state is
    /// always the first thing on screen; the stage's button, when it has one, is *outside* the
    /// scroll at the bottom of the box, where a long paragraph cannot push it out of reach. What
    /// the box guarantees is the thing that matters to the canvas below it: the same height while
    /// watching, confirming and seized (`KeyboardTestLayout.statusCardHeight`).
    private func statusCard(_ presentation: KeyTestPresentation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol(for: presentation.stage))
                    .font(.system(size: TemperTypeScale.body))
                    .foregroundStyle(theme.color(.accentMuted))
                    .accessibilityHidden(true)

                Text(presentation.headline)
                    .temperBody()
                    .foregroundStyle(theme.color(.text))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("keytest.headline")

                Spacer(minLength: 8)

                if let code = presentation.code {
                    Text(code)
                        .temperTechnical(size: TemperTypeScale.micro)
                        .foregroundStyle(theme.color(.textMuted))
                        .accessibilityIdentifier("keytest.code")
                }

                stageBadge(presentation)
            }

            // The paragraph, scrolling rather than truncated: a stage whose words run past the
            // box is still readable in full, which is the point of saying them at all.
            ScrollView(.vertical) {
                Text(presentation.detail)
                    .temperCaption()
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("keytest.detail")
            }

            if let action = presentation.action {
                actionButton(action)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        // The reserved box: the canvas below starts at the same y whatever this says.
        .frame(height: KeyboardTestLayout.statusCardHeight, alignment: .top)
        // The whole card is one stop for VoiceOver: the state, then the paragraph, then
        // (when there is one) the button, which stays its own element.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(presentation.accessibilityIdentifier)
        .accessibilityLabel(Text(presentation.headline))
        .accessibilityValue(Text(presentation.detail))
    }

    /// The one button a consent state offers. Requesting is the prompt; refusing earlier
    /// leaves System Settings, which is opened by URL so the pane is a click away.
    private func actionButton(_ action: KeyTestAction) -> some View {
        Button {
            switch action {
            case .requestConsent:
                // The request is the route's, not the pane's: this button has no model.
                requestConsent()
            case .openSettings:
                if let url = URL(string: InputMonitoringConsent.settingsURLString) {
                    NSWorkspace.shared.open(url)
                }
            }
        } label: {
            Text(action.label)
        }
        .buttonStyle(TemperPrimaryButtonStyle())
        .accessibilityIdentifier("keytest.action")
        .padding(.top, 2)
    }
    // MARK: - The capture bar

    /// The capture bar: the optional half of the test, and every escape from it.
    ///
    /// It is a **fixed** region like the status card and the footer, so turning capture on
    /// cannot move the canvas a person is watching. Its two facts are stated in the same
    /// paragraph and never conflated: which keyboard is being tested, and that capture is
    /// global — every keyboard on this Mac — because an event tap has no per-device
    /// attribution (ADR 0007).
    private func captureBar(_ capture: KeyTestCaptureSurface) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: capture.isCapturing ? "keyboard.badge.ellipsis" : "hand.raised")
                .font(.system(size: TemperTypeScale.body))
                .foregroundStyle(theme.color(.accentMuted))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(capture.headline)
                    .temperBody()
                    .foregroundStyle(theme.color(.text))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("keytest.capture.headline")

                ScrollView(.vertical) {
                    Text(capture.detail)
                        .temperCaption()
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("keytest.capture.detail")
                }
            }

            Spacer(minLength: 8)

            if let action = capture.action {
                captureActionButton(action)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        // The reserved box: the canvas below starts at the same y whether capture is off, on
        // or refused.
        .frame(height: KeyboardTestLayout.captureBarHeight, alignment: .top)
        .background(theme.color(capture.isCapturing ? .surfaceRaised : .canvas))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("keytest.capture")
        .accessibilityLabel(Text("Keyboard Test capture"))
        .accessibilityValue(Text(capture.accessibilityValue))
    }

    /// The bar's one button. Stop is the prominent style, because the way out must be the most
    /// obvious control on the surface while keys are being held back.
    @ViewBuilder
    private func captureActionButton(_ action: KeyTestCaptureAction) -> some View {
        if action == .stopCapture {
            Button { performCapture(action) } label: { Text(action.label) }
                .buttonStyle(TemperPrimaryButtonStyle())
                .fixedSize()
                .accessibilityIdentifier("keytest.capture.action")
                .help("Stop holding keys back from other apps")
        } else {
            Button { performCapture(action) } label: { Text(action.label) }
                .buttonStyle(TemperSecondaryButtonStyle())
                .fixedSize()
                .accessibilityIdentifier("keytest.capture.action")
                .help("Stop keys from typing into the app behind this window")
        }
    }

    /// One word for which stage is on screen, so a screenshot says it without reading.
    private func stageBadge(_ presentation: KeyTestPresentation) -> some View {        Text(badge(for: presentation.stage))
            .temperMicro()
            .foregroundStyle(theme.color(.textMuted))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay {
                Capsule().strokeBorder(theme.color(.border), lineWidth: TemperBorder.width)
            }
            .accessibilityHidden(true)
    }

    private func badge(for stage: KeyTestPresentation.Stage) -> String {
        switch stage {
        case .observing: "Watching"
        case .checkingConsent, .needsConsent: "Permission"
        case .scoping: "Finding it"
        case .cannotIdentifyPort, .noHIDInterface, .noBluetoothHIDNode: "No device"
        case .needsConfirmation: "Confirm"
        case .seized: "Seized"
        case .notPermitted, .captureFailed: "Stopped"
        }
    }

    private func symbol(for stage: KeyTestPresentation.Stage) -> String {
        switch stage {
        case .observing: "waveform.path.ecg"
        case .checkingConsent, .needsConsent, .notPermitted: "hand.raised"
        case .scoping: "magnifyingglass"
        case .cannotIdentifyPort, .noHIDInterface: "questionmark.circle"
        case .noBluetoothHIDNode: "keyboard.badge.ellipsis"
        case .needsConfirmation: "keyboard"
        case .seized: "exclamationmark.triangle"
        case .captureFailed: "xmark.octagon"
        }
    }

    // MARK: - The layer strip

    /// The layers, with the drawn one marked — and the word **inferred** where the layer is
    /// an inference rather than a choice. Pinning a layer is what a person does when the
    /// inference is not what they wanted to look at.
    private func layerStrip(canvas: KeyTestCanvas) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(canvas.layers) { chip in
                    layerChip(chip)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
        }
        .accessibilityIdentifier("keytest.layers")
        // The inference, in words, beside the strip that says "inferred" in a badge: a
        // badge alone would leave the *reason* unsaid.
        .overlay(alignment: .trailing) {
            if let reason = canvas.layer.reason {
                Text("Layer shown by inference")
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
                    .padding(.trailing, 24)
                    .help(reason)
                    .accessibilityHidden(true)
            }
        }
    }

    /// One layer chip. Pinning a layer is what a person does when the inference is not the
    /// layer they wanted to look at; tapping the drawn, non-inferred layer returns to the
    /// keymap's own first layer.
    private func layerChip(_ chip: KeyTestObservation.LayerChip) -> some View {
        let isShown = chip.isDrawn
        let fill = theme.color(isShown ? .surfaceRaised : .surface)
        let border = theme.color(isShown ? .accentMuted : .border)
        let width = isShown ? 2.0 : TemperBorder.width
        let shape = RoundedRectangle(cornerRadius: TemperRadius.md, style: .continuous)

        return Button {
            pinLayer(isShown && !chip.isInferred ? nil : chip.layerID)
        } label: {
            HStack(spacing: 4) {
                Text(chip.name)
                    .temperCaption()
                    .foregroundStyle(theme.color(isShown ? .text : .textMuted))

                if chip.isInferred {
                    Text("inferred")
                        .temperMicro()
                        .foregroundStyle(theme.color(.accentMuted))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background { shape.fill(fill) }
            .overlay { shape.strokeBorder(border, lineWidth: width) }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("keytest.layer.\(chip.layerID)")
        .accessibilityLabel(Text(chip.name))
        .accessibilityValue(Text(chipLabelValue(chip)))
        .accessibilityAddTraits(isShown ? [.isButton, .isSelected] : .isButton)
        .help("Show the \(chip.name) layer")
    }

    private func chipLabelValue(_ chip: KeyTestObservation.LayerChip) -> String {
        if chip.isInferred { return "inferred, shown" }
        return chip.isDrawn ? "shown" : ""
    }

    // MARK: - The canvas

    private func keymapCanvas(
        document: KeymapDocument,
        layer: KeymapLayer,
        canvas: KeyTestCanvas
    ) -> some View {
        let glowing = Set(canvas.glowingPositions)
        let unobservable = canvas.unobservable

        return GeometryReader { proxy in
            let framing = KeymapCanvasFraming.framing(
                content: document.geometry.contentBounds,
                in: proxy.size,
                padding: 18,
                zoom: KeymapZoom.fit
            )

            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    theme.color(.canvas)

                    ForEach(document.geometry.keycaps) { keycap in
                        let label = document.label(forKey: keycap.position, in: layer)
                        TestKeycapView(
                            position: keycap.position,
                            drawing: framing.viewport.drawing(of: keycap),
                            label: label,
                            isGlowing: glowing.contains(keycap.position),
                            glowCount: canvas.glows.count { glow in
                                glow.hits.contains { $0.layerID == layer.id && $0.position == keycap.position }
                            },
                            isUnobservable: unobservable.positions.contains(keycap.position)
                        )
                    }
                }
                .frame(width: framing.drawSize.width, height: framing.drawSize.height, alignment: .topLeading)
            }
            // The room this canvas was given, in the column's own space. Reported after
            // layout rather than while drawing, and only to a caller that asked for it.
            .onAppear { onCanvasFrame?(proxy.frame(in: .named(Self.paneSpace))) }
            .onChange(of: proxy.size) { _, _ in
                onCanvasFrame?(proxy.frame(in: .named(Self.paneSpace)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("keytest.canvas.layer.\(layer.id)")
        .accessibilityLabel(Text("Keyboard Test canvas, \(document.layoutName), \(canvas.layer.label) layer"))
        // What a VoiceOver user hears for the whole canvas: the layer (saying inferred),
        // every glow, and what is unobservable — or that nothing is being watched, so the
        // absence of a glow is never read as a keymap with nothing bound. The keycaps below
        // carry their own binding and whether they are lit, so the two readings agree.
        .accessibilityValue(Text(canvas.accessibilityValue))
    }

    // MARK: - The footer: the limits, stated

    /// The limits, in a box whose height does not depend on how much they say.
    ///
    /// The shared-binding sentences are the one thing here whose **count** changes with what a
    /// person presses, so the whole strip is a reserved box: the count of them, then the
    /// sentences, then the standing rule and this layer's unobservable keys, all inside one scroll
    /// view. One key held, or eight, the canvas above keeps the same room and the fitted keyboard
    /// neither moves nor rescales. In the ordinary case — a handful of ambiguous keys — that copy
    /// fits the reserved height, so the standing rule is readable without scrolling anything
    /// (`KeyboardTestLayout.footerHeight`); a genuinely large number of held keys scrolls the
    /// strip rather than dropping what it says.
    private func footer(canvas: KeyTestCanvas?) -> some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: KeyboardTestLayout.footerRowGap) {
                if let canvas {
                    if let ambiguityNote = canvas.ambiguityNote {
                        Text(ambiguityNote)
                            .temperCaption()
                            .foregroundStyle(theme.color(.textMuted))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("keytest.ambiguity")
                    }

                    if !canvas.ambiguityNotes.isEmpty {
                        // The count, so the strip says how much it holds before anything scrolls
                        // out of sight. The sentences below it are the explanation; this is only
                        // how many of them there are.
                        Text(Self.sharedBindingCount(canvas.ambiguityNotes.count))
                            .temperMicro()
                            .foregroundStyle(theme.color(.accentMuted))
                            .accessibilityIdentifier("keytest.shared-binding.count")
                    }

                    ForEach(canvas.ambiguityNotes, id: \.self) { note in
                        Text(note)
                            .temperCaption()
                            .foregroundStyle(theme.color(.textMuted))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("keytest.shared-binding")
                    }
                }

                Text(KeyTestUnobservable.standing)
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("keytest.unobservable.standing")

                // Capture's own limit, in the footer where the standing rules live: a person
                // reads what capture does before they turn it on, and without scrolling the
                // bar above.
                Text(KeyTestCaptureSurface.standing)
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("keytest.capture.standing")

                if let summary = canvas?.unobservable.summary {
                    Text(summary)
                        .temperCaption()
                        .foregroundStyle(theme.color(.textMuted))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("keytest.unobservable.keys")
                }

                if let failure = keymapFailure {
                    Text(failure)
                        .temperCaption()
                        .foregroundStyle(theme.color(.textMuted))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("keytest.keymap.failed")
                }
            }
            // The strip's own width, so every sentence still wraps at the column's width rather
            // than unfolding into one line the scroll view would pan across.
            .frame(maxWidth: .infinity, alignment: .leading)
            // What the copy wants, against the room the strip reserves: the one measurement that
            // says whether a person has to scroll to read the standing rule.
            .background {
                GeometryReader { proxy in
                    Color.clear.onAppear { onFooterContentHeight?(proxy.size.height) }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        // The reserved box: the canvas above ends at the same y however many notes there are.
        .frame(height: KeyboardTestLayout.footerHeight, alignment: .topLeading)
    }

    /// `1 shared binding`, `3 shared bindings` — the count of sentences in the strip.
    private static func sharedBindingCount(_ count: Int) -> String {
        count == 1 ? "1 shared binding" : "\(count) shared bindings"
    }
}

/// The room the Keyboard Test reserves for the two regions whose copy changes while a person
/// watches the canvas — the status card above it and the footer below it.
///
/// The canvas is drawn **fitted** to whatever room the column gives it
/// (`KeymapCanvasFraming.framing(…, zoom: .fit)`), so a region that sizes itself to its own text
/// hands the canvas a different height per state and the keyboard jumps and rescales under the
/// person pressing keys. Both regions are therefore fixed boxes: their content scrolls inside
/// them when it does not fit, and the canvas keeps the remainder — which is the same remainder
/// for a given window, whatever is being said.
///
/// The numbers are measured from the surface itself, in the units the copy is set in
/// (`TemperTypeScale`, one caption line = 15 points at the interface font's default leading).
enum KeyboardTestLayout {
    /// The gap the footer's rows are stacked with, and the height one row of caption copy adds
    /// with its gap.
    static let footerRowGap: Double = 6
    private static let captionLine: Double = 15

    /// The footer's reserved height: its own vertical padding, the standing unobservable rule
    /// (three caption lines at 1200 points wide), capture's own standing rule (three more),
    /// this layer's unobservable keys, the shared-binding count, and **up to three**
    /// shared-binding sentences — twelve lines of copy and six gaps.
    ///
    /// Three shared-binding sentences is the ordinary case, not an arbitrary bound: the owner's
    /// own keymap binds U, I and O on two layers each, so holding those three shows three
    /// sentences. The extra line is slack for a window narrow enough to wrap a standing rule
    /// onto a fourth line, so the ordinary case still reads without scrolling anything at 1000
    /// points wide; a fourth sentence, or a window narrower still, scrolls this strip and
    /// nothing else.
    static let footerHeight: Double = 24 + 12 * captionLine + 6 * footerRowGap

    /// The room the footer's **copy** has inside that reserved height — the strip less its own
    /// vertical padding. The ordinary case fits this without scrolling, which is what
    /// `KeyboardTestLayoutTests` measures the real copy against.
    static let footerContentHeight: Double = footerHeight - 24

    /// The status card's reserved height: the tallest card that can be on screen **while the
    /// keymap is drawn** — watching, confirming the keyboard, seized, the Bluetooth absence — plus
    /// a caption line of slack for a wrapped headline.
    ///
    /// Measured at 1200 points wide, those stages are 70 to 85 points tall; a consent stage's much
    /// longer paragraph, and its button, do not fit and are not meant to — the paragraph scrolls
    /// inside the card and the button sits outside the scroll, so the one control a refused
    /// consent state offers is never scrolled out of reach. What matters here is that no state the
    /// surface can be in while a person is watching the canvas can change this height.
    static let statusCardHeight: Double = 100

    /// The capture bar's reserved height: its own vertical padding, the headline, and two
    /// caption lines of detail. The bar sits between the status card and the canvas, so it is
    /// fixed for the same reason they are — a region that grew when capture started would move
    /// the keyboard under the person turning it on. A paragraph longer than the box scrolls
    /// inside it, and the button sits outside that scroll, always reachable.
    static let captureBarHeight: Double = 74
}

/// One keycap of the test: the binding it holds, and whether it is lit.
///
/// A keycap here is not a control — the test is a read-out, not an editor — so it is one
/// accessibility element with a label (its position), a value (its binding, and that it is
/// lit) and no actions. The glow is paint *and* the value, because a lit keycap that only
/// changed colour would be invisible to a screen reader.
private struct TestKeycapView: View {
    @Environment(\.temperTheme) private var theme

    let position: Int
    let drawing: KeycapDrawing
    let label: KeycapLabel
    let isGlowing: Bool

    /// How many of the pressed usages this key produces. A key that produces more than one
    /// (a `&mt`'s modifier and its keycode) is still one glow, so this is only used to
    /// keep the accessibility sentence honest.
    let glowCount: Int

    /// Whether pressing this key emits nothing the test can see (`&trans`, `&none`, a layer
    /// key). Marked with a dim dot rather than left looking like a key that failed to light.
    let isUnobservable: Bool

    var body: some View {
        let rect = drawing.rect

        return VStack(spacing: max(1, rect.height * 0.02)) {
            if let micro = label.microCopy {
                Text(micro)
                    .font(theme.font(.technical, size: secondarySize(rect)))
                    .foregroundStyle(theme.color(.textMuted))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }

            Text(label.primary)
                .font(theme.font(.technical, size: primarySize(rect), weight: isGlowing ? .semibold : .medium))
                .foregroundStyle(theme.color(isGlowing ? .onAccent : .text))
                .lineLimit(2)
                .minimumScaleFactor(0.4)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, rect.width * 0.08)
        .frame(width: rect.width, height: rect.height)
        .background {
            RoundedRectangle(cornerRadius: cornerRadius(rect), style: .continuous)
                .fill(theme.color(isGlowing ? .accent : .surface))
        }
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius(rect), style: .continuous)
                .strokeBorder(
                    theme.color(isGlowing ? .accentMuted : .border),
                    lineWidth: isGlowing ? 2 : TemperBorder.width
                )
        }
        // The glow, over the fill: a ring rather than a shadow so it survives a light
        // appearance and any canvas colour, and does not move the key.
        .overlay {
            if isGlowing {
                RoundedRectangle(cornerRadius: cornerRadius(rect), style: .continuous)
                    .strokeBorder(theme.color(.accentMuted).opacity(0.55), lineWidth: 3)
                    .blur(radius: 3)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isUnobservable {
                Circle()
                    .fill(theme.color(.textMuted).opacity(0.45))
                    .frame(width: max(4, min(7, rect.height * 0.09)))
                    .padding(max(2, rect.height * 0.07))
                    .accessibilityHidden(true)
            }
        }
        .rotationEffect(
            .degrees(drawing.rotationDegrees),
            anchor: UnitPoint(x: drawing.rotationAnchor.x, y: drawing.rotationAnchor.y)
        )
        .position(x: rect.midX, y: rect.midY)
        .animation(TemperMotion.curve(), value: isGlowing)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("keytest.key.\(position)")
        .accessibilityLabel(Text("Key \(position)"))
        .accessibilityValue(Text(accessibleValue))
    }

    /// The key's binding, then its state. Written as one sentence because a keycap has one
    /// value slot, and "which key, what it is bound to, is it lit" is one answer.
    private var accessibleValue: String {
        var parts = [label.spokenBinding]
        if isGlowing {
            parts.append("lit up now")
        }
        if isUnobservable {
            parts.append("emits nothing the test can see")
        }
        return parts.joined(separator: ", ")
    }

    private func cornerRadius(_ rect: CGRect) -> Double {
        min(TemperRadius.md + 2, min(rect.width, rect.height) * 0.16)
    }

    private func primarySize(_ rect: CGRect) -> Double {
        min(max(rect.height * 0.3, 7), TemperTypeScale.body)
    }

    private func secondarySize(_ rect: CGRect) -> Double {
        min(max(rect.height * 0.21, 6), TemperTypeScale.micro)
    }
}

#Preview {
    KeyboardTestView(session: EditorSession())
        .temperTheme()
        .frame(width: 900, height: 620)
}
