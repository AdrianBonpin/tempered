import SwiftUI

/// The **Keyboard Test**: the canvas, lit by the keys a person actually presses.
///
/// The surface is a header and a canvas. The header says the state in a headline, two pills and
/// the capture control; **About this test**, behind the ⓘ beside them, carries the prose that
/// explains it. The canvas is what the page is for, and it gets everything left over.
///
/// The header is never blank. Whatever is happening — checking consent, needing it, refused, no
/// HID interface, two candidates, seized, failed, observing — the headline says which, because a
/// test that shows nothing is indistinguishable from a test that is broken. A state a person has
/// to *act* on keeps one more line: its reason, and the button that answers it.
///
/// The keymap is drawn whenever it has been read, **even when nothing is being observed**: it
/// is then unlit — no glow, no inferred layer, no "held open by" claim — and the header says
/// why. Only a keymap that could not be read at all (a locked session's refused read) leaves
/// the pane without one, because then there is genuinely nothing to draw.
///
/// Three limits are stated on the surface itself rather than left to be discovered
/// (ADR 0004: the honest degraded state, not a silent claim). Each is now in two places — a
/// glance and a sentence — because a limit nobody reads is the same as an unstated one:
///
/// - the layer on screen is **inferred** from the presses: the `Inferred layers` pill on the
///   header, the strip's own badge, and the press that forced it in **About this test**. The
///   protocol carries no active-layer notification;
/// - `&trans`, `&none` and layer keys emit nothing a HID observer can see: the footer's count of
///   them, the rule and this layer's own keys in **About this test**, and the whole rule in the
///   canvas's spoken value;
/// - two keys that share a binding both glow: the footer's count, the sentences in **About this
///   test**, and the spoken value of the count.
///
/// It is drawn only where a session offers it (`KeyboardTestOffer`): absent in Demo Mode, and
/// offered over a cable and over Bluetooth — where the scoping it can prove differs, so the
/// header's reason says how sure it is, which is why nothing here asks whether the session is a
/// demo.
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
/// ## The chrome is a header, a strip and one line of facts
///
/// The owner's complaint was density, not dishonesty: six blocks of prose sat above and below the
/// canvas, and the canvas got the remainder. So the prose moved rather than disappeared
/// (`KeyTestChrome`):
///
/// - **the header** — one bar, in a reserved box: the headline, the two state pills, the capture
///   control and the ⓘ. A state a person must act on adds one note line (two caption lines) under
///   the headline: its reason. While the test is watching a keymap that note line is empty;
/// - **the layer strip and the canvas** — unchanged;
/// - **the footer** — the dynamic facts in one line: how many keys share a binding, and how many
///   this layer hides. Nothing to say, nothing drawn;
/// - **About this test** — the ⓘ's popover, which carries every sentence the surface used to
///   print, whole: the inference, the unobservable rule with this layer's own keys, capture's
///   scope and every escape, the shared-binding sentences, and why the keymap could not be read.
///
/// ## The canvas never moves while a person watches it
///
/// The keymap is drawn fitted to the room the column gives it, so **any** change in the height of
/// the rows above or below re-fits it: the keyboard jumps and rescales under the pointer while a
/// person presses keys. Both variable regions are therefore reserved rather than sized to their
/// copy (`KeyboardTestLayout`):
///
/// - the **header** is a fixed box per **state**: the note line's two caption lines are reserved
///   only in the states that draw a note (a consent, a seized device, a failure), and the ordinary
///   state — watching a keymap it can draw — hands those lines to the canvas. The box never
///   depends on how many keys are lit, so a glow cannot move the keyboard;
/// - the **footer** keeps one height whatever the number of shared-binding notes, so the first
///   note a press produces cannot move the keyboard that produced it. Its text is the count, so
///   the strip stays one line however many sentences stand behind it.
struct KeyboardTestPane: View {
    let presentation: KeyTestPresentation
    let document: KeymapDocument?
    let keymapFailure: String?

    /// Show a layer, or return to the keymap's own first one (`nil`).
    let pinLayer: (UInt32?) -> Void

    /// Ask macOS for Input Monitoring — the model's call, offered by the consent state's button
    /// and by nothing else in the app.
    let requestConsent: () -> Void

    /// What the header's capture pill and control say and offer.
    ///
    /// Defaulted to the machine's resting state so the layout tests that host this pane can
    /// draw it without a model; the app always passes the model's current value.
    var capture: KeyTestCaptureSurface = KeyTestCaptureSurface.make(
        machine: KeyTestCaptureMachine(),
        deviceName: nil
    )

    /// Carries out the header's one capture action. The view decides *who* may be asked; the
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

    /// How tall the footer's copy really is — so a test can prove the strip stays one line, and
    /// therefore that the canvas's room cannot depend on how many notes there are. Also `nil` in
    /// the app, for the same reason.
    var onFooterContentHeight: ((CGFloat) -> Void)?

    @Environment(\.temperTheme) private var theme

    /// Whether **About this test** is open. The header's ⓘ owns it; nothing else opens it.
    @State private var isShowingAbout = false

    /// Anything here that animates — the pills changing state — must not, when the person has
    /// asked the system for less motion.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The narrowest this route is measured at. Below it the header and its note wrap so hard
    /// that the column's *minimum* height runs into thousands of points — and
    /// `NavigationSplitView` takes its detail column's minimum height as gospel, so a measurement
    /// at a hundred points wide inflates the window exactly as an unbounded height does. 360 is
    /// where the copy still reads a phrase to a line, and a keyboard canvas narrower than that is
    /// not worth drawing.
    private static let minimumWidth: Double = 360

    /// The coordinate space the canvas reports its frame in — the column `BoundedHeight`
    /// gives — so the measurement is the canvas's room in this route and not in a window that
    /// a test does not have.
    private static let paneSpace = "keytest.pane"

    var body: some View {
        BoundedHeight(minimumWidth: Self.minimumWidth) {
            VStack(alignment: .leading, spacing: 0) {
                header(presentation)

                TemperRule()

                // The keymap is drawn whenever it was read — even while nothing is being
                // watched, unlit, with the header saying why. A canvas-less pane under a header
                // that explains its own absence is the thing this surface must not be.
                if let drawn = drawnCanvas {
                    layerStrip(canvas: drawn.canvas)

                    TemperRule()

                    keymapCanvas(document: drawn.document, layer: drawn.layer, canvas: drawn.canvas)

                    TemperRule()

                    footer(presentation)
                } else {
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .coordinateSpace(name: Self.paneSpace)
        }
        .background(theme.color(.canvas))
    }

    /// What there is to draw, or `nil` when there is nothing to draw it from.
    ///
    /// The canvas, the layer strip and the footer are one block: a layer that the keymap does not
    /// have is not drawn, and a footer under no canvas would be counting keys nobody can see.
    private var drawnCanvas: (document: KeymapDocument, layer: KeymapLayer, canvas: KeyTestCanvas)? {
        guard let document,
              let canvas = presentation.canvas,
              let layer = document.layer(id: canvas.layer.layerID)
        else { return nil }
        return (document, layer, canvas)
    }

    // MARK: - The header

    /// One bar: what is happening, in a headline, two pills and a control — plus, for a state a
    /// person has to act on, one note line of reason under it.
    ///
    /// The bar is a box of a fixed height **per state** (`KeyboardTestLayout.headerHeight(showingNote:)`):
    /// a state with nothing to explain — watching a keymap it can draw, which is the ordinary
    /// state — reserves one row and hands the note line's two caption lines to the canvas below,
    /// while confirming, seizing and failing reserve the note line as well. The height never
    /// depends on *how many keys are lit*, which is what keeps the fitted keyboard still under
    /// the person pressing them: a glow cannot change a state, and only a state changes the box.
    private func header(_ presentation: KeyTestPresentation) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: symbol(for: presentation.stage))
                        .font(.system(size: TemperTypeScale.body))
                        .foregroundStyle(theme.color(.accentMuted))
                        .accessibilityHidden(true)

                    Text(presentation.headline)
                        .temperBody()
                        .foregroundStyle(theme.color(.text))
                        // One line, whatever it says: the header's height is the canvas's
                        // stability, and the whole sentence is the spoken value below and the
                        // situation paragraph in **About this test**.
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .accessibilityIdentifier("keytest.headline")

                    ForEach(presentation.pills) { pill in
                        pillView(pill)
                    }

                    if let clause = presentation.captureClause {
                        Text(clause)
                            .temperMicro()
                            .foregroundStyle(theme.color(.accentMuted))
                            .fixedSize()
                            .accessibilityIdentifier("keytest.capture.clause")
                    }
                }

                noteLine(presentation)
            }
            Spacer(minLength: 8)

            if let code = presentation.code {
                Text(code)
                    .temperTechnical(size: TemperTypeScale.micro)
                    .foregroundStyle(theme.color(.textMuted))
                    .fixedSize()
                    .accessibilityIdentifier("keytest.code")
            }

            // At most one of these is ever on screen: the route's own action belongs to a state
            // that is not watching anything, and the capture control only exists once a keyboard
            // is watched (`KeyTestCaptureMachine.modeForAccess`).
            if let action = presentation.action {
                actionButton(action)
            }

            if let captureAction = presentation.capture.action {
                captureButton(captureAction)
            }

            aboutButton(presentation)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        // The reserved box: one row, plus the note line only in the states that draw one.
        .frame(
            height: KeyboardTestLayout.headerHeight(showingNote: presentation.headerNote != nil),
            alignment: .leading
        )
        // The whole bar is one stop for VoiceOver: the state and the whole reason, then the
        // pills, the controls and the ⓘ in their own order.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(presentation.accessibilityIdentifier)
        .accessibilityLabel(Text(presentation.headline))
        .accessibilityValue(Text(presentation.detail))
    }

    /// The reason the state is what it is: two caption lines inside the header's box, and nothing
    /// at all while the test is watching a keymap it can draw — the ordinary state, which is why
    /// the note is not a blank band under the header any more.
    ///
    /// It is the first two lines of `presentation.detail` here, cut with an ellipsis at the
    /// column's width, and the whole paragraph — untruncated — is the situation section of
    /// **About this test** and the header's spoken value. Nothing that matters to acting on the
    /// state is *only* in the popover: a state with an action shows its reason and its button
    /// together, which is the whole point of the note line.
    @ViewBuilder
    private func noteLine(_ presentation: KeyTestPresentation) -> some View {
        if let note = presentation.headerNote {
            Text(note)
                .temperCaption()
                .foregroundStyle(theme.color(.textMuted))
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: KeyboardTestLayout.headerNoteHeight, alignment: .top)
                .accessibilityIdentifier("keytest.detail")
                .help(note)
        }
    }

    /// One state pill: two or three words, and the whole sentence it stands for as its spoken
    /// value.
    private func pillView(_ pill: KeyTestPill) -> some View {
        let text = theme.color(pill.tone == .accent ? .accentMuted : .textMuted)
        let border = theme.color(pill.tone == .accent ? .accentMuted : .border)

        return Text(pill.text)
            .temperMicro()
            .foregroundStyle(text)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background { Capsule().fill(theme.color(pill.tone == .accent ? .surfaceRaised : .canvas)) }
            .overlay { Capsule().strokeBorder(border, lineWidth: TemperBorder.width) }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier(pill.identifier)
            .accessibilityLabel(Text(pill.text))
            .accessibilityValue(Text(pill.spoken))
            .help(pill.help ?? pill.text)
            .animation(reduceMotion ? nil : TemperMotion.curve(), value: pill.text)
    }

    /// The ⓘ: every sentence the surface used to print, one click away and never summarised.
    private func aboutButton(_ presentation: KeyTestPresentation) -> some View {
        Button {
            isShowingAbout.toggle()
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: TemperTypeScale.body))
                .foregroundStyle(theme.color(.textMuted))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("keytest.about")
        .accessibilityLabel(Text(KeyTestAbout.title))
        .accessibilityHint(Text("Opens what this test reads, what it cannot see, and what capture does."))
        .help(KeyTestAbout.title)
        .popover(isPresented: $isShowingAbout, arrowEdge: .bottom) {
            KeyTestAboutView(about: presentation.about(keymapFailure: keymapFailure))
        }
    }

    /// The one button a consent or failure state offers. Requesting is the prompt; refusing
    /// earlier leaves System Settings, which is opened by URL so the pane is a click away.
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
        .fixedSize()
        .accessibilityIdentifier("keytest.action")
    }

    /// The header's capture control. Stop is the prominent style, because the way out must be the
    /// most obvious control on the surface while keys are being held back.
    @ViewBuilder
    private func captureButton(_ action: KeyTestCaptureAction) -> some View {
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
        // The inference, in words, beside the strip that says "inferred" in a badge: a badge alone
        // would leave the *reason* unsaid. The header's pill says the same thing, and the press
        // that forced the layer is the tooltip here and a sentence in **About this test**.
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
        // every glow, the unobservable rule and this layer's own hidden keys — or that nothing
        // is being watched, so the absence of a glow is never read as a keymap with nothing
        // bound. The keycaps below carry their own binding and whether they are lit, so the two
        // readings agree.
        .accessibilityValue(Text(canvas.accessibilityValue))
    }

    // MARK: - The footer: the dynamic facts, one line

    /// The one line under the canvas: how many keys share a binding, and how many this layer
    /// hides. `nil` is a line with nothing in it.
    ///
    /// It is a reserved box even when it says nothing, because the counts appear as a person
    /// presses keys: a strip that grew on the first ambiguous press would re-fit the keyboard
    /// under the hand that pressed it. The sentences behind the counts — which keys, and why —
    /// are in **About this test**, and the spoken value of each count here.
    private func footer(_ presentation: KeyTestPresentation) -> some View {
        let facts = presentation.footer

        return HStack(spacing: KeyboardTestLayout.footerRowGap) {
            if let shared = facts?.sharedBindings {
                Text(shared)
                    .temperMicro()
                    .foregroundStyle(theme.color(.accentMuted))
                    .accessibilityIdentifier("keytest.shared-binding.count")
                    .accessibilityLabel(Text(shared))
                    .accessibilityValue(Text(facts?.spoken ?? ""))
            }

            if facts?.sharedBindings != nil, facts?.unobservable != nil {
                Text("·")
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityHidden(true)
            }

            if let hidden = facts?.unobservable {
                Text(hidden)
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("keytest.unobservable.keys")
                    .accessibilityLabel(Text(hidden))
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        // What the copy wants, against the room the strip reserves: the measurement that says
        // the strip is one line, and therefore that the canvas cannot depend on the notes.
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { onFooterContentHeight?(proxy.size.height) }
                    .onChange(of: proxy.size) { _, size in onFooterContentHeight?(size.height) }
            }
        }
        // The reserved box: the canvas above ends at the same y however many notes there are.
        .frame(height: KeyboardTestLayout.footerHeight, alignment: .leading)
    }
}

/// **About this test**: the sentences the surface used to print around the canvas, in full.
///
/// A fixed frame around a scrolling column, because the content is honestly long — the
/// unobservable rule, the keys this layer hides, capture's scope and every escape are several
/// paragraphs, and none of them may be shortened to fit. A person opens it when they want to
/// know, and closes it to look at the keyboard again.
private struct KeyTestAboutView: View {
    let about: KeyTestAbout
    @Environment(\.temperTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(KeyTestAbout.title)
                    .temperBody()
                    .fontWeight(.semibold)
                    .foregroundStyle(theme.color(.text))

                Text(KeyTestAbout.route)
                    .temperTechnical(size: TemperTypeScale.micro)
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("keytest.about.route")

                ForEach(about.sections) { section in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(section.title)
                            .temperMicro()
                            .foregroundStyle(theme.color(.accentMuted))

                        Text(section.prose)
                            .temperCaption()
                            .foregroundStyle(theme.color(.textMuted))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier(section.id)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
        .frame(width: 420, height: 480)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("keytest.about.content")
    }
}

/// The room the Keyboard Test reserves for the two regions whose copy changes while a person
/// watches the canvas — the header above it and the one line of facts below it.
///
/// The canvas is drawn **fitted** to whatever room the column gives it
/// (`KeymapCanvasFraming.framing(…, zoom: .fit)`), so a region that sizes itself to its own text
/// hands the canvas a different height per state and the keyboard jumps and rescales under the
/// person pressing keys. Both regions are therefore fixed boxes for a given state: their content
/// is clipped or scrolled inside them, and the canvas keeps the remainder — which is the same
/// remainder for a
/// given window, whatever is being said.
///
/// The numbers are measured from the surface itself, in the units the copy is set in
/// (`TemperTypeScale`, one caption line = 15 points at the interface font's default leading).
enum KeyboardTestLayout {
    /// The gap between the footer's facts.
    static let footerRowGap: Double = 8

    /// One caption line — the unit the note line and the footer are measured in.
    private static let captionLine: Double = 15

    /// The header's reserved height when it carries a note: its own vertical padding, one row
    /// (the headline, the pills, the code and the controls — the tallest of which is a 28-point
    /// button) and the note line's **two** caption lines.
    ///
    /// Two lines and not one because the note is a *reason*: a consent state, a seized device and
    /// a platform failure all say why they are what they are, and one ellipsised line would make
    /// the reason unreadable at the width the column is actually drawn at.
    static let headerHeight: Double = 72

    /// The header's reserved height when the state has nothing to explain — the ordinary state,
    /// where the test is watching a keymap it can draw. It is `headerHeight` less the note line,
    /// so the canvas below takes back the band the note would have reserved.
    ///
    /// The box depends on **whether this state draws a note**, never on how many keys are lit: a
    /// glow is not a state, so the fitted keyboard still cannot move under the person pressing
    /// keys (`KeyboardTestLayoutTests` pins both halves).
    static let headerRowHeight: Double = headerHeight - headerNoteHeight

    /// The note line's reserved height inside the header: two caption lines (30). Outside the
    /// header's own padding because `noteLine` sets it directly, and dropped entirely in a state
    /// that draws no note.
    static let headerNoteHeight: Double = 2 * captionLine

    /// The header's height for one state: the note's two lines only where there is a note.
    static func headerHeight(showingNote note: Bool) -> Double {
        note ? headerHeight : headerRowHeight
    }

    /// The footer's reserved height: one line of micro copy and its breathing room. One line,
    /// because the footer carries counts rather than sentences now — and the same line whether
    /// there is one note or eight.
    static let footerHeight: Double = 26

    /// The room the footer's copy has inside that reserved height. One line is what the strip is
    /// for; `KeyboardTestLayoutTests` measures the real copy against this to prove it.
    static let footerContentHeight: Double = footerHeight - 10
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
