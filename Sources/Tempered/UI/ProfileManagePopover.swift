import SwiftUI

/// One Profile row's manage machinery: the popover, the delete confirmation, and the draft they
/// edit — applied to whatever content the caller wraps in it.
///
/// ## Why a container rather than a button
///
/// The popover has to be *anchored* to something, and the alert it can raise has to survive the
/// popover. Both are why this is a container around the row rather than a button on it: a row's
/// verbs are revealed (`ProfileRowReveal`), so a glyph that owned the popover would take the popover
/// away the moment the pointer moved into it — and the alert, raised after the popover is dismissed,
/// would go with the surface that raised it. The row is always drawn; anchoring on it makes the
/// popover and the confirmation both outlive the pointer, the reveal, and a sidebar too narrow for
/// the glyph that opened them.
///
/// ## Why it owns the draft
///
/// The popover edits a **draft** (`Profile.Metadata`) and the store holds the truth, so the two have
/// to be reconciled exactly once per interaction: a title commits on Return, on the Done button, or
/// when the popover closes; an icon or a colour commits on the click that chose it, because a click
/// is a complete decision. Closing is therefore a commit, which means the *reasons* for closing have
/// to be known here — a dismissal that asks for the delete confirmation must not first write the
/// draft, or the delete would race a save of the profile it is about to remove
/// (`isDismissingForDelete`).
///
/// The draft is `nil` while it still says exactly what the store holds, and the popover binds
/// through that: a popover closed and opened again starts from the stored Profile, with no reset
/// whose timing a person could see. That is what replaced "set the draft when the button is
/// pressed" when the button stopped being the only thing that could open it.
///
/// The alert lives here rather than inside the popover on purpose: on macOS raising the alert puts
/// the popover away, and an alert hosted by the content that is going away is dismissed with it.
/// This surface outlives the popover, so the confirmation it raised survives the surface that asked
/// for it.
///
/// ## What it is not
///
/// It is not where metadata is edited — `ProfilesModel.update` is, through the store — and it offers
/// nothing free-form: the icons are `ProfileIcon.allCases` (curated SF Symbols) and the colours are
/// `ProfileColor.allCases` (the design tokens' accent presets), which is the spec's open question 4
/// answered in one place.
struct ProfileManageSurface<Content: View>: View {
    let profile: Profile
    let profiles: ProfilesModel

    /// Whether the popover is open. The row owns it, because three things open it: the glyph, the
    /// `⋯` menu, and the row's VoiceOver actions.
    @Binding var isPresented: Bool

    let content: Content

    /// The edit in progress, or `nil` while it says what the store holds.
    @State private var draft: Profile.Metadata?

    /// The profile a confirmed delete would remove, or `nil` when nothing is being asked.
    @State private var pendingDelete: Profile?

    /// Whether the popover is closing *because* a delete was asked for — the one dismissal that
    /// must not write the draft first.
    @State private var isDismissingForDelete = false

    init(
        profile: Profile,
        profiles: ProfilesModel,
        isPresented: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) {
        self.profile = profile
        self.profiles = profiles
        self._isPresented = isPresented
        self.content = content()
    }

    /// The stored profile itself, so a change made here is drawn here: the row's copy of the value
    /// is a snapshot, and the popover must show what the store now holds.
    private var stored: Profile {
        profiles.profiles.first { $0.id == profile.id } ?? profile
    }

    /// What the popover edits: the draft, or the stored Profile while nothing has been changed.
    private var editing: Binding<Profile.Metadata> {
        Binding(
            get: { draft ?? stored.metadata },
            set: { draft = $0 }
        )
    }

    var body: some View {
        content
            .popover(isPresented: $isPresented, arrowEdge: .trailing) {
                ProfileManagePopover(
                    profile: stored,
                    profiles: profiles,
                    draft: editing,
                    icons: ProfileIcon.allCases,
                    colors: ProfileColor.allCases,
                    onCommit: commit,
                    onDuplicate: duplicate,
                    onDelete: askToDelete,
                    onDone: {
                        commit()
                        isPresented = false
                    },
                    // Every dismissal is a commit — Escape, Done, or a click outside — so a typed
                    // title is never silently dropped. The delete path is the exception, and says
                    // so (`isDismissingForDelete`).
                    onDismiss: close
                )
            }
            .alert(
                ProfileSectionCopy.deleteTitle(pendingDelete ?? stored),
                isPresented: deleteConfirmation,
                presenting: pendingDelete
            ) { doomed in
                Button(ProfileSectionCopy.deleteConfirmLabel, role: .destructive) {
                    isPresented = false
                    Task { await profiles.delete(doomed) }
                }
                .accessibilityIdentifier("profile.manage.delete.confirm")

                Button("Cancel", role: .cancel) {
                    // Nothing is dropped by cancelling — not the profile, and not the edit that
                    // was typed before the question was asked.
                    isDismissingForDelete = false
                    commit()
                }
            } message: { _ in
                Text(ProfileSectionCopy.deleteDetail)
            }
    }

    // MARK: - The verbs

    /// Writes the draft, unless it says what is stored — a write that changes nothing is not a
    /// write — or unless the popover is closing to ask about a delete.
    private func commit() {
        guard !isDismissingForDelete, let draft else { return }
        let current = stored
        guard draft != current.metadata else { return }
        Task { await profiles.update(current, metadata: draft) }
    }

    /// The popover went away: commit what it holds, then forget the draft so the next opening
    /// starts from the store again.
    private func close() {
        commit()
        draft = nil
    }

    /// The copy lands in the list as the model makes it — titled "… Copy", with its own id — and
    /// the popover stays open on the profile it is editing.
    private func duplicate() {
        let current = stored
        Task { await profiles.duplicate(current) }
    }

    /// Asks first: the confirmation is this surface's alert, which the popover's own going away
    /// cannot take with it.
    private func askToDelete() {
        isDismissingForDelete = true
        pendingDelete = stored
    }

    private var deleteConfirmation: Binding<Bool> {
        Binding(
            get: { pendingDelete != nil },
            set: { isAsking in
                guard !isAsking else { return }
                pendingDelete = nil
            }
        )
    }
}

/// One Profile row's manage verb: the glyph that asks `ProfileManageSurface` for its popover.
///
/// A real button, not a drawn glyph with a tap gesture: what Full Keyboard Access can focus and
/// press, what VoiceOver announces by its label rather than its shape, and what a UI test can click.
/// Its label is the caller's, so the row draws all three verbs the same size.
struct ProfileManageButton<Label: View>: View {
    let profile: Profile

    /// Whether the popover is open. The row owns the value; this button is one of three ways to set
    /// it (the others are the row's `⋯` menu and its VoiceOver actions).
    @Binding var isPresented: Bool

    @ViewBuilder let label: Label

    var body: some View {
        Button {
            isPresented = true
        } label: {
            label
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ProfileSectionCopy.manageLabel(profile))
        .accessibilityIdentifier("sidebar.profile.manage")
        .help(ProfileSectionCopy.manageHelp)
    }
}

/// The popover itself: rename, re-icon, re-colour, duplicate, delete — in that order, which
/// is the order a person changes their mind in.
///
/// It is data-driven (`icons`, `colors`) so the curated sets are the only choices that can
/// exist here, and every control is a labelled button, so the surface is usable without a
/// mouse and legible to VoiceOver. The draft it edits is a `Binding`: it belongs to the
/// button, which is what decides when a change is written.
private struct ProfileManagePopover: View {
    @Environment(\.temperTheme) private var theme

    let profile: Profile
    let profiles: ProfilesModel
    @Binding var draft: Profile.Metadata
    let icons: [ProfileIcon]
    let colors: [ProfileColor]
    let onCommit: () -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void
    let onDone: () -> Void
    let onDismiss: () -> Void

    private var isBusy: Bool { profiles.isSaving }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            titleField

            choiceSection(ProfileSectionCopy.iconLabel) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 6), count: 6), spacing: 6) {
                    ForEach(icons) { icon in
                        iconButton(icon)
                    }
                }
            }

            choiceSection(ProfileSectionCopy.colorLabel) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(20), spacing: 8), count: 5), spacing: 8) {
                    ForEach(colors) { color in
                        colorButton(color)
                    }
                }
            }

            if isBusy {
                Text(ProfileSectionCopy.writing)
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("profile.manage.writing")
            }

            if let failure = profiles.saveFailure {
                Text(failure)
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("profile.manage.failed")
            }

            footer
        }
        .padding(14)
        .frame(width: 268, alignment: .leading)
        .background(theme.color(.surfaceRaised))
        // A click outside the popover, or Escape, is still a finished edit: the draft is
        // written on the way out unless the dismissal was a delete being asked about.
        .onDisappear(perform: onDismiss)
    }

    /// What is being managed: the colour dot, the icon and the title as the draft would draw
    /// them, so a choice is visible before it is confirmed by the row behind the popover.
    private var header: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(draft.color.rgb.color)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)

            Image(systemName: draft.icon.symbolName)
                .font(.system(size: TemperTypeScale.small))
                .foregroundStyle(draft.color.rgb.color)
                .accessibilityHidden(true)

            Text(ProfileSectionCopy.manageTitle)
                .temperBody()
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("profile.manage.heading")

            Spacer(minLength: 0)
        }
    }

    /// The name, as a field a person can reach with the keyboard. Return commits it, which is
    /// what a field on macOS means by "done with this word".
    private var titleField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(ProfileSectionCopy.titleLabel)
                .temperMicro()
                .foregroundStyle(theme.color(.textMuted))

            TextField(ProfileSectionCopy.titleLabel, text: $draft.title)
                    .onSubmit(onCommit)
                .disabled(isBusy)
                .accessibilityLabel(ProfileSectionCopy.titleLabel)
                .accessibilityIdentifier("profile.manage.title")
                .help(ProfileSectionCopy.titleHelp)
        }
    }

    private func choiceSection<Content: View>(
        _ label: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .temperMicro()
                .foregroundStyle(theme.color(.textMuted))
                .accessibilityAddTraits(.isHeader)

            content()
        }
    }

    /// One icon from the curated set. Selection is a ring, not a colour change, so it reads
    /// without colour vision; the button's spoken label is the icon's own name.
    private func iconButton(_ icon: ProfileIcon) -> some View {
        let isChosen = draft.icon == icon

        return Button {
            draft.icon = icon
            onCommit()
        } label: {
            Image(systemName: icon.symbolName)
                .font(.system(size: TemperTypeScale.small))
                .foregroundStyle(theme.color(isChosen ? .text : .textMuted))
                .frame(width: 26, height: 26)
                .background {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isChosen ? theme.color(.surface) : .clear)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(
                            isChosen ? theme.color(.accentMuted) : theme.color(.border),
                            lineWidth: TemperBorder.width
                        )
                }
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .accessibilityLabel(icon.title)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("profile.manage.icon.\(icon.rawValue)")
        .help(icon.title)
    }

    /// One swatch from the design tokens' palette. The chosen one wears a ring *outside* the
    /// swatch — a shape, not a shade — because a colour choice must be readable as a choice to
    /// someone who cannot see the colour, and a ring drawn in `text` has the contrast the
    /// palette guarantees where a tick drawn on the fill does not. "Blue, selected" is what
    /// VoiceOver says.
    private func colorButton(_ color: ProfileColor) -> some View {
        let isChosen = draft.color == color

        return Button {
            draft.color = color
            onCommit()
        } label: {
            Circle()
                .fill(color.rgb.color)
                .frame(width: 18, height: 18)
                .overlay {
                    Circle().strokeBorder(theme.color(.border), lineWidth: TemperBorder.width)
                }
                .overlay {
                    if isChosen {
                        Circle()
                            .strokeBorder(theme.color(.text), lineWidth: 1.5)
                            .padding(-3)
                    }
                }
                .padding(3)
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .accessibilityLabel(color.title)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("profile.manage.color.\(color.rawValue)")
        .help(color.title)
    }

    /// Duplicate and delete, then the way out. Delete is spelled with the ellipsis that
    /// promises a confirmation and drawn in the palette's `red` accent — the destructive verb
    /// is not the same colour as the safe one.
    private var footer: some View {
        HStack(spacing: 8) {
            Button(ProfileSectionCopy.duplicateAction, action: onDuplicate)
                .buttonStyle(TemperSecondaryButtonStyle())
                .disabled(isBusy)
                .accessibilityIdentifier("profile.manage.duplicate")
                .help(ProfileSectionCopy.duplicateHelp)

            Button(ProfileSectionCopy.deleteAction, action: onDelete)
                .buttonStyle(TemperSecondaryButtonStyle())
                .disabled(isBusy)
                .accessibilityIdentifier("profile.manage.delete")
                .help(ProfileSectionCopy.deleteHelp(profile))

            Spacer(minLength: 0)

            // Escape closes the popover — committing what was typed, like every other
            // dismissal — so a person never has to reach for the pointer to put it away.
            Button(ProfileSectionCopy.doneLabel, action: onDone)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("profile.manage.done")
        }
    }
}
