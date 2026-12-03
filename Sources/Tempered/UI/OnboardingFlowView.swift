import SwiftUI

/// The first-run flow: Welcome → Input Monitoring → Accessibility → Ready, over the connect screen.
///
/// The shape is deliberate, and it is Vorssaint's because each part earned it:
///
/// - a **fixed sheet** whose content scrolls above a **pinned navigation bar**, so a step
///   taller than the window can never clip the Back, Skip and Continue controls;
/// - Back, capsule page dots, then the prominent button — the same three places on every
///   step, so where you are never needs a numbered list;
/// - each step headed by a tile, a title and a subtitle, drawn in Tempered's tokens rather
///   than another app's colours;
/// - the permission as a **card** with a live status pill, what it powers and what happens
///   without it, refreshed while the step is open.
///
/// It never blocks anything (ADR 0006): Skip and Escape end it from any step, and neither
/// grants nor denies anything. It is a screen a person opens, not a gate — and it is shown
/// **at most once per install** (`OnboardingModel.presentOnFirstRun` records the show when
/// the sheet is presented, not when it is dismissed).
///
/// ## The sheet's surface
///
/// The flow paints the canvas token — the same `canvas` the editor's canvas and the connect
/// screen use — twice over: the container's background, and `presentationBackground` for the
/// sheet *window* itself, so no system material or chrome inset can sit behind or around the
/// painted area. Measured from window captures rather than by eye: in the dark appearance the
/// sheet's pixels are `#0A0A0B` at its centre, three points inside each edge, and six points
/// inside a rounded corner — the canvas token, edge to edge, and the same value the app's own
/// canvas has with no sheet open.
///
/// One consequence is worth writing down, because it looks like a bug and is not one: while
/// any sheet is attached, macOS lifts the *presenting* window by about 4% white, so the app
/// behind the flow reads `#141417` in the dark appearance (`#151517` while the app is not
/// key) instead of `#0A0A0B`. That is the platform's sheet presentation, not this view's
/// paint: a blank AppKit window with a plain `beginSheet` — no SwiftUI, no Tempered code —
/// measures the same lift, `#151517` against its own `#0A0A0B`. No sheet can change it, so
/// the sheet keeps the canvas token, and the difference a person sees at its edge is the
/// window behind it being lifted.
///
/// ## Motion
///
/// Each step introduces itself: its rows cross-fade and rise a few points, 40 ms apart, the
/// header tile settles on a small spring, and the Ready step's seal scales in once. All of it
/// is decoration over a real layout — nothing is hidden from VoiceOver, nothing blocks a
/// click, and with **Reduce Motion** on there is no movement at all: the rows cross-fade in
/// place, at once, and the seal and the bloom are simply drawn (`TemperMotion.stagger`).
///
/// ## Accessibility
///
/// Each step's title carries the heading trait, the dots announce "Step N of 4", the
/// two permission cards and the Ready step's three summary rows are one stop each with a
/// label and a value, and every control is a real `Button` — so the whole flow is
/// completable from the keyboard: Tab between controls, Space to press, Return for the
/// primary action, Escape to leave.
struct OnboardingFlowView: View {
    let model: OnboardingModel
    let session: EditorSession

    @Environment(\.temperTheme) private var theme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Whether this step's rows have made their entrance. Reset (without animation) on every
    /// step change, so each step introduces itself once and only once.
    @State private var revealed = false

    /// The Ready step's single accent beat: the seal scaling in, and one ring blooming out of
    /// the header tile. Set once when the last step arrives, never repeated.
    @State private var readyBeat = false

    /// The sheet's fixed size. Content scrolls inside it; the navigation bar does not.
    /// 560 pt is tall enough for the permission card's four lines and its action without
    /// leaving the welcome step mostly empty.
    private static let size = CGSize(width: 620, height: 560)

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
            }

            TemperRule()

            navigationBar
        }
        .frame(width: Self.size.width, height: Self.size.height)
        // The sheet's own surface, stated rather than inherited, in two places: the container
        // paints the canvas token, and `presentationBackground` gives the sheet *window* that
        // same fill — so there is no system material or chrome inset behind or around the
        // painted area. The fill is allowed past the safe area so it reaches the sheet's
        // rounded edge; see the type's doc comment for the measurements behind this.
        .background(theme.color(.canvas).ignoresSafeArea())
        .presentationBackground(theme.color(.canvas))
        // A sheet closes by its own controls, not by a stray click on the connect
        // screen behind it: Skip is the visible way out and Escape is the keyboard one.
        //
        // No identifier on this container: SwiftUI inherits a container's identifier into
        // its children, which would clobber every control's own (the same reason
        // `RootView` keeps identifiers on individual elements).
        .interactiveDismissDisabled()
        // The live state: read once as the step opens, then polled while it is visible so
        // a grant made in System Settings shows up on return.
        .task { await model.watchAccess() }
        // The introduction, once per step. The reset is packed into a transaction that
        // disables animation so the *new* step's rows start hidden rather than animating
        // backwards out of the previous step's place; the yield then lets that land in one
        // frame before the entrance runs.
        .task(id: model.step) {
            var reset = Transaction()
            reset.disablesAnimations = true
            withTransaction(reset) {
                revealed = false
                readyBeat = false
            }
            await Task.yield()
            revealed = true
            if model.step == .ready { readyBeat = true }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.refreshAccess()
                model.refreshAccessibility()
            }
        }
    }

    // MARK: - The step header

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            headerTile

            VStack(alignment: .leading, spacing: 4) {
                Text(model.step.title)
                    .temperTitle()
                    .foregroundStyle(theme.color(.text))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("onboarding.title")

                Text(model.step.subtitle)
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("onboarding.subtitle")
            }

            Spacer(minLength: 0)
        }
    }

    /// The 56 pt tile: the app's own icon on Welcome, an accent-tinted symbol tile on the
    /// two steps after it.
    private var headerTile: some View {
        RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
            .fill(theme.color(.accent).opacity(0.12))
            .frame(width: 56, height: 56)
            .overlay {
                RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
                    .strokeBorder(theme.color(.accentMuted).opacity(0.55), lineWidth: TemperBorder.width)
            }
            .overlay {
                if let symbol = model.step.symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 26, weight: .regular))
                        .foregroundStyle(theme.color(.accentMuted))
                        // The Ready step's beat: the seal is drawn closed, and scales from a
                        // small ghost of itself into place. Reduce Motion keeps it still.
                        .scaleEffect(reduceMotion ? 1 : (readyBeat ? 1 : 0.62))
                        .opacity(reduceMotion ? 1 : (readyBeat ? 1 : 0.35))
                        .animation(reduceMotion ? nil : TemperMotion.settle(), value: readyBeat)
                } else {
                    AppIconView(size: 44)
                }
            }
            .overlay {
                // One ring, blooming out of the tile as the Ready step arrives. Drawn only
                // when there is motion to give it, never hit-testable, never announced.
                if model.step == .ready && !reduceMotion {
                    Circle()
                        .stroke(theme.color(.accentMuted).opacity(0.45), lineWidth: TemperBorder.width)
                        .frame(width: 56, height: 56)
                        .scaleEffect(readyBeat ? 1.6 : 0.9)
                        .opacity(readyBeat ? 0 : 0.9)
                        .animation(.easeOut(duration: 0.45), value: readyBeat)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            // The tile settles rather than snaps, on every step.
            .scaleEffect(reduceMotion ? 1 : (revealed ? 1 : 0.9))
            .animation(reduceMotion ? TemperMotion.curve() : TemperMotion.settle(), value: revealed)
            .accessibilityHidden(true)
    }

    // MARK: - The step's content

    @ViewBuilder
    private var content: some View {
        switch model.step {
        case .welcome: welcomeContent
        case .inputMonitoring: permissionContent
        case .accessibility: accessibilityContent
        case .ready: readyContent
        }
    }

    /// Welcome: what Tempered is already said by the subtitle; these are the three promises
    /// a first run needs to know before it touches anything.
    private var welcomeContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            welcomeRow(
                index: 0,
                symbol: "arrow.down.to.line",
                title: "Edits land in the keyboard",
                detail: "Studio writes go to the keyboard you are connected to, and nothing is held back on this Mac."
            )
            welcomeRow(
                index: 1,
                symbol: "folder",
                title: "Profiles stay on this Mac",
                detail: "A Profile is a named snapshot stored by Tempered — never the keyboard's live state."
            )
            welcomeRow(
                index: 2,
                symbol: "sparkles",
                title: "Demo Mode needs no keyboard",
                detail: "A synthetic Temper, always under its banner, so you can explore the editor before you connect."
            )
        }
    }

    private func welcomeRow(index: Int, symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: TemperTypeScale.emphasis))
                .foregroundStyle(theme.color(.accentMuted))
                .frame(width: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .temperBody()
                    .foregroundStyle(theme.color(.text))

                Text(detail)
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(detail))
        .modifier(StepEntrance(index: index, revealed: revealed))
    }

    /// The first permission: a card with the live state, what it powers, what happens
    /// without it, and the one action that still does anything in that state.
    private var permissionContent: some View {
        permissionCard(consent: model.consent) {
            if model.consent.needsSettings {
                if let url = model.settingsURL { NSWorkspace.shared.open(url) }
            } else {
                model.grant()
            }
        }
    }

    /// The second permission, in the same card: capture's consent, its own consequences, and
    /// its own request. The two steps are separate because the two decisions are (ADR 0007).
    private var accessibilityContent: some View {
        permissionCard(consent: model.accessibilityConsent) {
            if model.accessibilityConsent.needsSettings {
                if let url = model.accessibilitySettingsURL { NSWorkspace.shared.open(url) }
            } else {
                model.grantAccessibility()
            }
        }
    }

    /// One permission card, drawn for either consent. `PermissionConsentCopy` is what makes
    /// this one card instead of two that drift: the sentences stay in the consent types, and
    /// the flow only decides where the button leads.
    private func permissionCard(
        consent: some PermissionConsentCopy,
        perform: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Text(consent.cardTitle.uppercased())
                    .temperMicro()
                    .tracking(0.8)
                    .foregroundStyle(theme.color(.accentMuted))

                Spacer(minLength: 8)

                statusPill(consent)
            }

            Text(consent.powers)
                .temperCaption()
                .foregroundStyle(theme.color(.textMuted))
                .fixedSize(horizontal: false, vertical: true)

            Text(consent.withoutIt)
                .temperCaption()
                .foregroundStyle(theme.color(.textMuted))
                .fixedSize(horizontal: false, vertical: true)

            if let label = consent.onboardingActionLabel {
                actionButton(consent: consent, label: label, perform: perform)
                    .padding(.top, 2)
            }

            if let note = consent.relaunchNote {
                Text(note)
                    .temperMicro()
                    .foregroundStyle(theme.color(.accentMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("onboarding.relaunch")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: theme.radius(.panel), style: .continuous)
                .fill(consent.isGranted ? theme.color(.accent).opacity(0.10) : theme.color(.surface))
        }
        .overlay {
            RoundedRectangle(cornerRadius: theme.radius(.panel), style: .continuous)
                .strokeBorder(
                    consent.isGranted ? theme.color(.accentMuted) : theme.color(.border),
                    lineWidth: TemperBorder.width
                )
        }
        // The card is one stop for VoiceOver, with the button inside it still its own
        // control (the same shape the Keyboard Test's consent card uses).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.card")
        .accessibilityLabel(Text(consent.cardTitle))
        .accessibilityValue(Text(consent.cardAccessibilityValue))
        .modifier(StepEntrance(index: 0, revealed: revealed))
    }

    /// The live status pill. It is spoken as well as drawn: a colour alone is never the
    /// only carrier of the state.
    private func statusPill(_ consent: some PermissionConsentCopy) -> some View {
        Text(consent.statusLabel)
            .temperMicro()
            .foregroundStyle(consent.isGranted ? theme.color(.onAccent) : theme.color(.textMuted))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background {
                Capsule().fill(consent.isGranted ? theme.color(.accent) : theme.color(.surfaceRaised))
            }
            .overlay {
                Capsule().strokeBorder(
                    consent.isGranted ? theme.color(.accent) : theme.color(.border),
                    lineWidth: TemperBorder.width
                )
            }
            .accessibilityLabel(Text("\(consent.cardTitle) status"))
            .accessibilityValue(Text(consent.statusLabel))
            .accessibilityIdentifier("onboarding.status")
    }

    /// Grant is the request; a recorded denial leaves only System Settings, which is opened
    /// by the pane's URL so the person does not have to hunt for it.
    private func actionButton(
        consent: some PermissionConsentCopy,
        label: String,
        perform: @escaping () -> Void
    ) -> some View {
        Button {
            perform()
        } label: {
            Text(label)
        }
        .buttonStyle(TemperPrimaryButtonStyle())
        .accessibilityIdentifier(consent.needsSettings ? "onboarding.settings" : "onboarding.grant")
    }

    // MARK: - Ready

    /// Ready: what is true at this moment, the three things a new person can actually do
    /// next, and then the two ways the flow hands back to the connect screen.
    ///
    /// The summary is read from the same sources the earlier steps use — the consent the
    /// permission step drew (`InputMonitoringConsent`) and the session itself — rather than
    /// restating what the flow hopes is true.
    private var readyContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            readinessSummary

            VStack(alignment: .leading, spacing: 10) {
                Text("WHAT NEXT")
                    .temperMicro()
                    .tracking(0.8)
                    .foregroundStyle(theme.color(.accentMuted))
                    .modifier(StepEntrance(index: 1, revealed: revealed))

                nextRow(
                    index: 2,
                    symbol: "keyboard",
                    title: "Edit a keymap",
                    detail: "Connect over Bluetooth LE or USB serial, and the editor writes straight to the keyboard."
                )
                nextRow(
                    index: 3,
                    symbol: "sparkles",
                    title: "Explore the editor in Demo Mode",
                    detail: "A synthetic Temper, under a banner you cannot dismiss, with no hardware needed."
                )
                nextRow(
                    index: 4,
                    symbol: "waveform.path.ecg",
                    title: "Open the Keyboard Test",
                    detail: "The keycap for the key you press lights up. It needs Input Monitoring; everything else works without it."
                )
            }

            // The step's ending, where it has always been.
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    model.finish()
                } label: {
                    Label("Connect a keyboard", systemImage: "keyboard")
                }
                .buttonStyle(TemperSecondaryButtonStyle())
                .accessibilityIdentifier("onboarding.connect")

                Button {
                    tryDemoMode()
                } label: {
                    Label("Try Demo Mode", systemImage: "sparkles")
                }
                .buttonStyle(TemperSecondaryButtonStyle())
                .accessibilityIdentifier("onboarding.demo")
            }
            .modifier(StepEntrance(index: 5, revealed: revealed))
        }
    }

    /// The three facts a person should know before they leave the flow: both permissions'
    /// live state, and whether a keyboard is connected (it usually is not — the connect
    /// screen is behind this sheet — but the flow is re-openable from Settings, where it may
    /// be).
    ///
    /// Both permissions are reported, not just the first: the flow asks two consents, and a
    /// summary that named one would leave a person unable to tell whether capture is on
    /// without reopening the test. Each row reads the same consent type its own step drew,
    /// so the summary cannot flatter a step that was skipped.
    private var readinessSummary: some View {
        VStack(alignment: .leading, spacing: 10) {
            permissionSummaryRow(
                model.consent,
                grantedDetail: "The Keyboard Test can watch the keys you press.",
                absentDetail: "The Keyboard Test says so until you allow it, and everything else works without it.",
                identifier: "onboarding.ready.permission"
            )

            TemperRule()

            permissionSummaryRow(
                model.accessibilityConsent,
                grantedDetail: "Capture can hold keys back from the app behind the test, while the test is open.",
                absentDetail: "Capture stays off until you allow it, and the test still lights every key you press.",
                identifier: "onboarding.ready.accessibility"
            )

            TemperRule()

            summaryRow(
                symbol: session.isConnected ? "keyboard.fill" : "keyboard",
                title: "Keyboard",
                value: keyboardValue,
                detail: keyboardDetail,
                identifier: "onboarding.ready.keyboard"
            )
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .temperPanel()
        .modifier(StepEntrance(index: 0, revealed: revealed))
    }

    /// One permission's summary row, drawn for either consent: the same tick-or-warning and
    /// the same live status label its own step showed, with a sentence that says what the
    /// state means for the Keyboard Test. Two consents, one row — the same reason the two
    /// steps share `permissionCard`.
    private func permissionSummaryRow(
        _ consent: some PermissionConsentCopy,
        grantedDetail: String,
        absentDetail: String,
        identifier: String
    ) -> some View {
        summaryRow(
            symbol: consent.isGranted ? "checkmark.circle.fill" : "exclamationmark.circle",
            title: consent.cardTitle,
            value: consent.statusLabel,
            detail: consent.isGranted ? grantedDetail : absentDetail,
            identifier: identifier
        )
    }

    private var keyboardValue: String {
        guard session.isConnected else { return "Not connected yet" }
        if session.isDemo { return "Demo Mode" }
        return session.deviceName.isEmpty ? "Connected" : session.deviceName
    }

    private var keyboardDetail: String {
        if session.isConnected {
            return session.isDemo
                ? "A synthetic Temper is connected. Leave the flow and the editor is behind it."
                : "Edits go straight to this keyboard."
        }
        return "The connect screen is right behind this sheet: Bluetooth LE, USB serial, or Demo Mode."
    }

    private func summaryRow(
        symbol: String,
        title: String,
        value: String,
        detail: String,
        identifier: String
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: TemperTypeScale.emphasis))
                .foregroundStyle(theme.color(.accentMuted))
                .frame(width: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .temperBody()
                        .foregroundStyle(theme.color(.text))

                    Spacer(minLength: 4)

                    Text(value)
                        .temperMicro()
                        .foregroundStyle(theme.color(.textMuted))
                }

                Text(detail)
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(Text("\(title): \(value)"))
        .accessibilityValue(Text(detail))
    }

    /// One "what next" line: a symbol, a short title and one sentence. Not a button — the two
    /// actions are the step's ending — so it is read as one element with a label and a value
    /// and is skipped by Tab.
    private func nextRow(index: Int, symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: TemperTypeScale.emphasis))
                .foregroundStyle(theme.color(.accentMuted))
                .frame(width: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .temperBody()
                    .foregroundStyle(theme.color(.text))

                Text(detail)
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("onboarding.ready.next.\(index - 2)")
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(detail))
        .modifier(StepEntrance(index: index, revealed: revealed))
    }

    /// Demo Mode from the last step: the flow ends first, then the session starts against
    /// the same Synthetic Temper the connect screen's card offers. The banner marks it as
    /// synthetic either way, so this cannot be mistaken for the person's keyboard.
    private func tryDemoMode() {
        model.finish()
        Task { await session.startDemo(.temper) }
    }

    // MARK: - The pinned navigation bar

    private var navigationBar: some View {
        HStack(spacing: 12) {
            Button("Back") {
                model.back()
            }
            .buttonStyle(TemperSecondaryButtonStyle())
            .disabled(!model.canGoBack)
            .accessibilityIdentifier("onboarding.back")

            Spacer(minLength: 8)

            pageDots

            Spacer(minLength: 8)

            Button("Skip") {
                model.finish()
            }
            .buttonStyle(TemperSecondaryButtonStyle())
            // Escape leaves the flow from any step, and grants and denies nothing.
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("onboarding.skip")

            Button(model.primaryTitle) {
                if model.step == .ready {
                    model.finish()
                } else {
                    model.advance()
                }
            }
            .buttonStyle(TemperPrimaryButtonStyle())
            // Return is the primary action on every step.
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("onboarding.continue")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(theme.color(.canvas))
    }

    /// Capsule page dots: the current step is a wider capsule in the accent, the rest are
    /// small and dim, and the row announces itself as "Step N of 4".
    private var pageDots: some View {
        HStack(spacing: 6) {
            ForEach(OnboardingStep.allCases) { step in
                Capsule()
                    .fill(step == model.step ? theme.color(.accent) : theme.color(.borderHover))
                    .frame(width: step == model.step ? 20 : 6, height: 6)
                    .animation(TemperMotion.curve(), value: model.step)
            }
        }
        // Drawn capsules have no accessible content of their own, so the row is one
        // explicit representation: a text that says where the flow is. That is what
        // VoiceOver reads, and what the UI test asserts.
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("onboarding.steps")
        .accessibilityLabel(Text("Step \(model.step.number) of \(OnboardingStep.count)"))
        .accessibilityRepresentation {
            Text("Step \(model.step.number) of \(OnboardingStep.count)")
                .accessibilityIdentifier("onboarding.steps")
        }
    }
}

// MARK: - The introduction

/// A row's introduction: it cross-fades in and rises a few points, staggered by its place in
/// the step. With **Reduce Motion** on it does not move at all — it cross-fades, all at once —
/// and the elements stay in the accessibility tree either way: nothing is removed, only drawn
/// at zero opacity for the length of one entrance.
private struct StepEntrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The row's position in its step, which is its place in the stagger.
    let index: Int

    /// Whether the step has made its entrance.
    let revealed: Bool

    func body(content: Content) -> some View {
        content
            .opacity(revealed ? 1 : 0)
            .offset(y: reduceMotion || revealed ? 0 : 8)
            .animation(animation, value: revealed)
    }

    private var animation: Animation {
        reduceMotion
            ? TemperMotion.curve()
            : TemperMotion.curve().delay(Double(index) * TemperMotion.stagger)
    }
}

#Preview {
    OnboardingFlowView(
        model: OnboardingModel(store: InMemoryPreferenceStore()),
        session: EditorSession()
    )
    .temperTheme()
}
