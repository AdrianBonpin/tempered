import SwiftUI

/// The sidebar's third section: the Profiles this app keeps, and the one action that adds
/// one.
///
/// It renders `ProfilesModel`'s four states and nothing else — an empty list explains
/// itself and points at "Save current state as Profile…", a store that could not be read
/// says so by name, a save in flight is visible, and a row shows the profile's colour, its
/// icon and its title.
///
/// What it deliberately does **not** do: apply a profile (ticket 13 — the validated Import
/// path) or import/export one as a file (ticket 14). What it does do, since ticket 12, is
/// manage one inline: each row carries `ProfileManageButton`, a popover that renames,
/// re-icons, re-colours, duplicates and deletes **that** profile — never a free-form icon or
/// colour picker, and never a write to the keyboard.
///
/// A row's actions are composed rather than owned: the manage button is one affordance in
/// the row's trailing `HStack`, so ticket 13's apply and ticket 14's file actions join that
/// row instead of replacing its menu.
struct ProfilesSection: View {
    let profiles: ProfilesModel
    let session: EditorSession

    @Environment(\.temperTheme) private var theme

    var body: some View {
        switch profiles.state {
        case .loading:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(ProfileSectionCopy.reading)
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
            }
            .accessibilityIdentifier("sidebar.profiles.reading")

        case .empty:
            Text(ProfileSectionCopy.emptyHeadline)
                .temperBody()
                .accessibilityIdentifier("sidebar.profiles.empty.headline")

            Text(ProfileSectionCopy.emptyDetail)
                .temperMicro()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("sidebar.profiles.empty.detail")

            saveRow

        case .ready(let stored):
            ForEach(stored) { profile in
                row(profile)
            }

            saveRow

            if let failure = profiles.saveFailure {
                failureRow(failure)
            }

        case .failed(let reason):
            Text(ProfileSectionCopy.failedHeadline)
                .temperBody()
                .foregroundStyle(theme.color(.text))
                .accessibilityIdentifier("sidebar.profiles.failed.headline")

            Text(ProfileSectionCopy.failedDetail)
                .temperMicro()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("sidebar.profiles.failed.detail")

            Text(reason)
                .temperMicro()
                .foregroundStyle(theme.color(.textMuted))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("sidebar.profiles.failed.reason")
        }
    }

    // MARK: - Rows

    /// One stored profile: its colour, its icon, its title, and the one affordance this
    /// ticket gives it.
    ///
    /// The colour is a dot *and* the icon's tint, because a colour alone is not a
    /// difference a colour-blind person can read — and the row's accessibility label names
    /// all three, so the tree says what the pixels do.
    private func row(_ profile: Profile) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(profile.color.rgb.color)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)

            Image(systemName: profile.icon.symbolName)
                .font(.system(size: TemperTypeScale.small))
                .foregroundStyle(profile.color.rgb.color)
                .accessibilityHidden(true)

            Text(profile.title)
                .temperBody()
                .lineLimit(1)
                .truncationMode(.tail)
                // The row's whole meaning in the tree: the glyph and the swatch beside it
                // are decorative and hidden, so the title carries all three facts a person
                // reads — and every row shares one identifier, which is what lets a test
                // count them.
                .accessibilityLabel(ProfileSectionCopy.rowLabel(profile))
                .accessibilityIdentifier("sidebar.profile.title")

            Spacer(minLength: 4)

            // The row's actions, composed rather than owned: ticket 13's apply and ticket
            // 14's file verbs join this HStack, and the manage popover stays one of them.
            HStack(spacing: 2) {
                ProfileManageButton(profile: profile, profiles: profiles)
            }
        }
        .padding(.vertical, 1)
        .help(ProfileSectionCopy.rowHelp(profile))
    }

    /// The one action this ticket adds. Disabled — with the reason in its tooltip — when
    /// there is no keyboard to read or the keyboard is locked, because a locked keyboard
    /// refuses the read the profile is made of.
    private var saveRow: some View {
        let hasKeyboard = session.studioClient != nil
        let isAvailable = hasKeyboard && !session.isLocked && !profiles.isSaving

        return Button {
            guard let client = session.studioClient else { return }
            Task {
                await profiles.saveCurrentState(using: client, deviceName: session.deviceName)
            }
        } label: {
            HStack(spacing: 6) {
                if profiles.isSaving {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "plus")
                        .font(.system(size: TemperTypeScale.micro, weight: .semibold))
                        .accessibilityHidden(true)
                }

                Text(ProfileSectionCopy.saveAction)
                    .temperCaption()
                    .foregroundStyle(theme.color(isAvailable ? .accentMuted : .textMuted))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
        .disabled(!isAvailable)
        .accessibilityIdentifier("sidebar.profiles.save")
        .help(ProfileSectionCopy.saveHelp(isLocked: session.isLocked, hasKeyboard: hasKeyboard) ?? "")
    }

    /// A save that failed, under the list it did not change. The list on screen is still
    /// the list on disk.
    private func failureRow(_ failure: String) -> some View {
        Text(failure)
            .temperMicro()
            .foregroundStyle(theme.color(.textMuted))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 2)
            .listRowSeparator(.hidden)
            .accessibilityIdentifier("sidebar.profiles.save.failed")
    }
}
