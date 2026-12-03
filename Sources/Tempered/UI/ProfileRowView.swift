import SwiftUI

/// When a Profile row's trailing verbs are drawn.
///
/// The row is quiet at rest — the colour dot, the icon, the title — and shows its verbs as soon as
/// it is **in play**. Three things put it in play, and no one of them is the only way in:
///
/// - **the pointer is over the row** (`isHovered`);
/// - **the row is the one in use** (`isSelected`): its Manage popover is open. That is also what
///   keeps the popover's anchor on screen while a person is reading the popover itself, since the
///   pointer has left the row by then. A Profile row is not part of the sidebar `List`'s selection
///   — that selection is a route (`AppRoute`) — so this is the row's own equivalent of being
///   selected, and it is the state a row is in while one of its verbs is doing something;
/// - **the row has keyboard focus** (`isFocused`), which is how a person with no pointer gets the
///   verbs on screen: the row is a focus stop, so Tab reveals them and the next Tab reaches them.
///
/// VoiceOver needs none of the three. Each verb is also a named accessibility action on the row's
/// title (`ProfileRowView.verbActions`), always — so a verb is pronounced and can be pressed
/// whether or not it is drawn. The reveal is never the only way to reach a verb; it is only the
/// way to *see* one.
///
/// A value rather than three loose `@State`s so the rule is one thing a test can pin
/// (`ProfileRowRevealTests`) instead of a condition buried in a view body.
struct ProfileRowReveal: Equatable {
    /// The pointer is over the row.
    var isHovered = false

    /// The row is the one in use: its popover is open.
    var isSelected = false

    /// The keyboard is somewhere in this row — on the row itself or on one of its verbs.
    var isFocused = false

    /// Whether the verbs are drawn.
    var isRevealed: Bool { isHovered || isSelected || isFocused }

    /// The reveal's fade, or `nil` when the person has asked for reduced motion — in which case
    /// the verbs appear and disappear without a transition, because the motion *is* the only
    /// thing the animation adds.
    func animation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: Self.fade)
    }

    /// Short on purpose: the verbs are an affordance arriving, not an entrance.
    static let fade: Double = 0.12
}

/// Whether a row's **Apply** may be offered, from the three facts that decide it. One value, so
/// the button's `disabled`, its tooltip and the row's VoiceOver action cannot disagree about it.
struct ProfileApplyAvailability: Equatable {
    /// The session has a keyboard to validate the Profile against.
    let hasKeyboard: Bool

    /// The keyboard is locked, and an apply writes.
    let isLocked: Bool

    /// Another apply is on the wire.
    let isBusy: Bool

    /// The three facts, from the two things that hold them. Main-actor because both are: a
    /// session's link and lock and an apply's progress are state the app reads on the main actor.
    @MainActor
    init(session: EditorSession, applying: ProfileApplyModel) {
        self.init(
            hasKeyboard: session.studioClient != nil,
            isLocked: session.isLocked,
            isBusy: applying.isBusy
        )
    }

    init(hasKeyboard: Bool, isLocked: Bool, isBusy: Bool) {
        self.hasKeyboard = hasKeyboard
        self.isLocked = isLocked
        self.isBusy = isBusy
    }

    /// Whether the verb may run: a keyboard to validate against, unlocked, and no apply in flight.
    var isAvailable: Bool { hasKeyboard && !isLocked && !isBusy }
}

/// One stored Profile, as the sidebar draws it: its colour, its icon, its title — and the verbs
/// that act on it.
///
/// It is a view of its own rather than a `@ViewBuilder` method on `ProfilesSection` for two
/// reasons. A row carries state the section must not share (whether the pointer is over it,
/// whether it has keyboard focus, whether its popover is open), and a row's layout is a thing that
/// breaks on its own: the sidebar is 190–280 points wide, and three verbs beside a title do not fit
/// at every width. `ProfileRowLayoutTests` hosts this view across that range and measures it, which
/// it could not do with a row buried in a section body.
///
/// ## Nothing wraps, at any width
///
/// The defect this row fixes: with the verbs spelled out, *Apply* broke mid-word — *App* over *ly*
/// — and the row grew to two lines. So the row's verbs are **icons**, never text: an SF Symbol
/// cannot wrap. Each one carries a `.help()` tooltip and an `accessibilityLabel` that names the
/// verb *and* the Profile, because a bare glyph is not a verb to anyone reading or hearing it.
///
/// If even three icons cannot fit — a row narrower than the sidebar's own minimum — the layout
/// degrades to one `⋯` menu (`ViewThatFits`) holding the same three verbs, rather than squeezing
/// them. The title is the part that gives way: `.lineLimit(1)`, and a lower `layoutPriority` than
/// the verbs, so a long title truncates while the verbs keep their width.
struct ProfileRowView: View {
    let profile: Profile
    let session: EditorSession
    let profiles: ProfilesModel
    let applying: ProfileApplyModel
    let availability: ProfileApplyAvailability
    /// The click path for **Apply** — the confirmation, the validated write, the reload.
    let onApply: (Profile) -> Void
    /// **Export…**, as the section spells it: the Profile written to a settings file.
    let onExport: (Profile) -> Void

    /// Where to report the row's own geometry, for the layout test that pins the no-wrap rule.
    /// `nil` in the app: a measurement is something a host asks for, not something a person sees.
    var onMeasure: ((ProfileRowMeasurement) -> Void)?

    /// Whether the row begins revealed. The app begins at rest; the layout test begins revealed,
    /// because a hosted row never receives a pointer and the no-wrap rule is about the row carrying
    /// three verbs.
    var startsRevealed = false

    @Environment(\.temperTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The pointer's answer. The row's only state of its own: the other two facts the reveal rule
    /// reads are the popover's (`isManaging`) and the keyboard's (`focus`).
    @State private var isHovered: Bool

    /// Whether this row's Manage popover is open, which is what `ProfileManageSurface` presents.
    @State private var isManaging = false

    /// Which part of the row the keyboard is on, if any. One value for the row and its three
    /// verbs, so "the keyboard is in this row" is one question rather than four that can disagree.
    @FocusState private var focus: RowFocus?

    init(
        profile: Profile,
        session: EditorSession,
        profiles: ProfilesModel,
        applying: ProfileApplyModel,
        availability: ProfileApplyAvailability,
        onApply: @escaping (Profile) -> Void,
        onExport: @escaping (Profile) -> Void,
        onMeasure: ((ProfileRowMeasurement) -> Void)? = nil,
        startsRevealed: Bool = false
    ) {
        self.profile = profile
        self.session = session
        self.profiles = profiles
        self.applying = applying
        self.availability = availability
        self.onApply = onApply
        self.onExport = onExport
        self.onMeasure = onMeasure
        self.startsRevealed = startsRevealed
        _isHovered = State(initialValue: startsRevealed)
    }

    var body: some View {
        // The manage surface wraps the whole row rather than the verbs it reveals, because its two
        // surfaces have to outlive the reveal: raising the delete confirmation puts the popover
        // away, and a surface hosted by content that is going away is dismissed with it — so the
        // alert hangs on the row, which is always drawn, and the popover on the row it acts on.
        ProfileManageSurface(profile: profile, profiles: profiles, isPresented: $isManaging) {
            contents
        }
    }

    /// The row as it is drawn: the colour dot, the icon, the title, and the verbs when the rule
    /// says so.
    private var contents: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(profile.color.rgb.color)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)

            Image(systemName: profile.icon.symbolName)
                .font(.system(size: TemperTypeScale.small))
                .foregroundStyle(profile.color.rgb.color)
                .accessibilityHidden(true)

            // The title is what gives way, never the verbs: one line, truncated at the tail, and
            // below the verbs' layout priority, so a row at the sidebar's minimum truncates the
            // name rather than compressing the affordances.
            Text(profile.title)
                .temperBody()
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
                // The row's whole meaning in the tree: the glyph and the swatch beside it are
                // decorative and hidden, so the title carries all three facts a person reads —
                // and every row shares one identifier, which is what lets a test count them.
                .accessibilityLabel(ProfileSectionCopy.rowLabel(profile))
                .accessibilityIdentifier("sidebar.profile.title")
                // Every verb, always, whether or not it is drawn. This is what makes the reveal
                // an affordance rather than a gate: VoiceOver reads these out of the tree at rest
                // and presses them without a pointer.
                .accessibilityActions { verbActions }
                // The title takes the room between the icon and the verbs and holds all of it,
                // rather than sharing it with a `Spacer` — a name cut to five characters while an
                // empty gap keeps its share was the other half of this row looking wrong. The floor
                // is what makes the fallback honest: below it the row hands its verbs to the `⋯`
                // menu instead of drawing them beside a name with nothing left of it.
                .frame(minWidth: 52, maxWidth: .infinity, alignment: .leading)

            verbs
                .layoutPriority(2)
        }
        .padding(.vertical, 1)
        // The whole row answers the pointer, not just the words in it.
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .help(ProfileSectionCopy.rowHelp(profile))
        // A focus stop of the row's own, so a keyboard can put the verbs on screen: they appear
        // when the row has focus, and the next Tab reaches them. Neither the ring nor the focus
        // is a second preference — it is the pointer's access, spelled for a keyboard.
        .focusable()
        .focusEffectDisabled()
        .focused($focus, equals: .row)
        .animation(reveal.animation(reduceMotion: reduceMotion), value: reveal.isRevealed)
        .background { rowMeasurement }
    }

    // MARK: - The verbs

    /// What the reveal rule says about this row, from the three facts it is defined on.
    private var reveal: ProfileRowReveal {
        ProfileRowReveal(isHovered: isHovered, isSelected: isManaging, isFocused: focus != nil)
    }

    /// The three verbs, or nothing at all while the row is at rest. The group is what reveals and
    /// what falls back: `ViewThatFits` is handed the three icons first, and the single `⋯` only if
    /// they do not fit the width the row was given.
    @ViewBuilder
    private var verbs: some View {
        if reveal.isRevealed {
            ViewThatFits(in: .horizontal) {
                verbIcons
                overflowMenu
            }
            .transition(.opacity)
        }
    }

    /// Apply, Manage and Export as three icon buttons. The group is `.fixedSize` and every glyph
    /// sits in a rigid frame: an icon that cannot shrink cannot wrap, and `ViewThatFits` is handed
    /// an honest ideal width to fit — which is what makes its second candidate reachable.
    private var verbIcons: some View {
        HStack(spacing: 1) {
            Button {
                onApply(profile)
            } label: {
                glyph("arrow.down.to.line", tint: theme.color(availability.isAvailable ? .accentMuted : .textMuted))
            }
            .buttonStyle(.plain)
            .disabled(!availability.isAvailable)
            .accessibilityLabel(ProfileSectionCopy.applyVerbLabel(profile))
            .accessibilityIdentifier("sidebar.profile.apply")
            .help(ProfileApplyCopy.actionHelp(profile, isLocked: availability.isLocked, hasKeyboard: availability.hasKeyboard))
            .focused($focus, equals: .apply)
            .background { measurement(\.apply) }

            ProfileManageButton(profile: profile, isPresented: $isManaging) {
                glyph("ellipsis.circle", tint: theme.color(.textMuted))
            }
            .focused($focus, equals: .manage)

            exportVerb
        }
        .fixedSize()
    }

    /// **Export…**: the Profile written out as a settings file, title, icon, colour, origin and
    /// payload. Never asks a keyboard anything, so it is always offered.
    private var exportVerb: some View {
        Button {
            onExport(profile)
        } label: {
            if profiles.isExporting {
                ProgressView().controlSize(.mini).frame(width: glyphSide, height: glyphSide)
            } else {
                glyph("square.and.arrow.up", tint: theme.color(.textMuted))
            }
        }
        .buttonStyle(.plain)
        .disabled(profiles.isExporting)
        .accessibilityLabel(ProfileSectionCopy.exportVerbLabel(profile))
        .accessibilityIdentifier("sidebar.profile.export")
        .help(ProfileSectionCopy.exportHelp(profile))
        .focused($focus, equals: .export)
    }

    /// The last resort, at a width where three icons would not fit: one menu holding the same
    /// three verbs. Still a labelled affordance — the glyph is never the whole of it.
    private var overflowMenu: some View {
        Menu {
            Button(ProfileApplyCopy.actionLabel) { onApply(profile) }
                .disabled(!availability.isAvailable)
            Button(ProfileSectionCopy.manageVerbLabel) { isManaging = true }
            Button(ProfileSectionCopy.exportAction) { onExport(profile) }
                .disabled(profiles.isExporting)
        } label: {
            glyph("ellipsis.circle", tint: theme.color(.textMuted))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(ProfileSectionCopy.moreVerbsLabel(profile))
        .accessibilityIdentifier("sidebar.profile.overflow")
        .help(ProfileSectionCopy.moreVerbsHelp)
        .focused($focus, equals: .overflow)
        .background { measurement(\.overflow) }
    }

    /// One verb's glyph. A fixed frame rather than the symbol's own size, so the three verbs are
    /// the same shape and the same target whatever their symbol's natural width is.
    private func glyph(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: TemperTypeScale.caption, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: glyphSide, height: glyphSide)
            .contentShape(Rectangle())
    }

    /// 16 points: a comfortable pointer target beside a 14-point title, and narrow enough that
    /// three of them fit a 190-point sidebar with room for a name.
    private var glyphSide: CGFloat { 16 }

    /// The same three verbs as named actions on the row, so VoiceOver reaches them at rest.
    @ViewBuilder
    private var verbActions: some View {
        Button(ProfileSectionCopy.applyVerbLabel(profile)) { onApply(profile) }
            .disabled(!availability.isAvailable)
        Button(ProfileSectionCopy.manageVerbLabel) { isManaging = true }
        Button(ProfileSectionCopy.exportVerbLabel(profile)) { onExport(profile) }
            .disabled(profiles.isExporting)
    }

    /// Which of the row's controls the keyboard is in.
    private enum RowFocus: Hashable {
        case row
        case apply
        case manage
        case export
        case overflow
    }

    // MARK: - Measuring the row

    /// The row's own size, so a layout test can tell a control that is taller than the row it sits
    /// in from one that is not.
    private var rowMeasurement: some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear { report { $0.rowHeight = proxy.size.height } }
                .onChange(of: proxy.size) { _, size in
                    report { $0.rowHeight = size.height }
                }
        }
    }

    /// One control's drawn size. `nil` when nobody is measuring, which is the app.
    private func measurement(_ field: WritableKeyPath<ProfileRowMeasurement, CGSize?>) -> some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear { report { $0[keyPath: field] = proxy.size } }
                .onChange(of: proxy.size) { _, size in
                    report { $0[keyPath: field] = size }
                }
        }
    }

    /// Reports what just changed. The host accumulates: a measurement arrives from each control on
    /// its own.
    private func report(_ change: (inout ProfileRowMeasurement) -> Void) {
        guard let onMeasure else { return }
        var measurement = ProfileRowMeasurement()
        change(&measurement)
        onMeasure(measurement)
    }
}

/// What a row's trailing verbs did with the width they were given.
///
/// A hosted SwiftUI view cannot be asked where it put one of its own controls — SwiftUI draws into
/// layers rather than `NSView`s — so a row reports its own geometry when a host asks for it
/// (`onMeasure`). `KeyboardTestPane`'s seams are the same trade, and this one is inert in the app:
/// it is `nil` unless a test sets it.
struct ProfileRowMeasurement: Equatable {
    /// The **Apply** control's size, or `nil` when the row drew a `⋯` menu instead.
    var apply: CGSize?
    /// The `⋯` menu's size, or `nil` when the row had room for the three verbs.
    var overflow: CGSize?
    /// The row's own height.
    var rowHeight: CGFloat?
}
