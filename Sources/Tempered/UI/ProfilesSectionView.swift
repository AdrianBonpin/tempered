import SwiftUI

/// The sidebar's third section: the Profiles this app keeps, and the one action that adds
/// one.
///
/// It renders `ProfilesModel`'s four states and nothing else — an empty list explains
/// itself and points at "Save current state as Profile…", a store that could not be read
/// says so by name, a save in flight is visible, and a row shows the profile's colour, its
/// icon and its title.
///
/// Since ticket 14 the section also offers the two **file** verbs — "Import…", beside the save
/// action, and "Export…", on each row — because a settings file works with no keyboard at all.
/// Under them sits the sentence that keeps the offline path honest
/// (`ProfileSectionCopy.importNote`): the file was checked against itself, and the check against
/// a keyboard happens when the Profile is applied.
///
/// What it deliberately does **not** do: apply a profile (ticket 13 — the validated Import
/// path), or rename and delete one (ticket 12 — the inline manage popover).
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
            importRow
            importNoteRow

            // A refusal can happen on a list that is still empty — that is the first-run case
            // this ticket exists for — so the report is drawn here too, not only under a list
            // that has something in it.
            if let report = profiles.fileReport {
                reportSection(report)
            }

        case .ready(let stored):
            ForEach(stored) { profile in
                row(profile)
            }

            saveRow
            importRow
            importNoteRow

            if let failure = profiles.saveFailure {
                failureRow(failure)
            }

            if let report = profiles.fileReport {
                reportSection(report)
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

            // The action is drawn and disabled rather than hidden, so the reason it cannot be
            // offered is readable here instead of being a missing button a person has to
            // explain to themselves.
            importRow
        }
    }

    // MARK: - Rows

    /// One stored profile: its colour, its icon, and its title.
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

            exportButton(profile)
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

    /// **Import…**: a settings file becomes a Profile, with no keyboard connected.
    ///
    /// Offered whenever the store is readable — a store this build could not read is never
    /// written over, so the button is disabled there and its tooltip says why
    /// (`ProfileSectionCopy.importHelp`). Nothing about a keyboard is required, which is the
    /// point: the read is a file.
    private var importRow: some View {
        let isUnreadable: Bool
        if case .failed = profiles.state { isUnreadable = true } else { isUnreadable = false }
        let isAvailable = !isUnreadable && !profiles.isImporting

        return Button {
            Task { await profiles.importProfile() }
        } label: {
            HStack(spacing: 6) {
                if profiles.isImporting {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: TemperTypeScale.micro, weight: .semibold))
                        .accessibilityHidden(true)
                }

                Text(ProfileSectionCopy.importAction)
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
        .accessibilityIdentifier("sidebar.profiles.import")
        .help(ProfileSectionCopy.importHelp(storeIsUnreadable: isUnreadable) ?? "")
    }

    /// **The sentence this ticket cannot leave unsaid**, under the action it qualifies: a file
    /// imported with no keyboard connected has been checked against itself, and the check
    /// against a keyboard is the apply. It is always on screen with the action, not only in a
    /// tooltip, because a tooltip is not where a person decides whether to trust a file.
    private var importNoteRow: some View {
        Text(ProfileSectionCopy.importNote)
            .temperMicro()
            .foregroundStyle(theme.color(.textMuted))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 1)
            .accessibilityIdentifier("sidebar.profiles.import.note")
    }

    /// **Export…**, on the row it exports: a Profile written out as a settings file, title,
    /// icon, colour, origin and payload. Never asks a keyboard anything, so it is always
    /// offered.
    private func exportButton(_ profile: Profile) -> some View {
        Button {
            Task { await profiles.export(profile) }
        } label: {
            if profiles.isExporting {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: TemperTypeScale.micro, weight: .semibold))
                    .foregroundStyle(theme.color(.textMuted))
            }
        }
        .buttonStyle(.plain)
        .disabled(profiles.isExporting)
        .accessibilityLabel("Export \(profile.title) to a settings file")
        .accessibilityIdentifier("sidebar.profile.export")
        .help(ProfileSectionCopy.exportHelp(profile))
    }

    /// What the last file verb did, under the list it changed or did not change: the headline,
    /// then every line (a structural refusal names one reason per part of the file).
    private func reportSection(_ report: ProfileFileReport) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: report.verdict == .done ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.system(size: TemperTypeScale.micro))
                    .foregroundStyle(theme.color(report.verdict == .done ? .accent : .accentMuted))
                    .accessibilityHidden(true)

                Text(report.headline)
                    .temperMicro()
                    .foregroundStyle(theme.color(.text))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sidebar.profiles.report.headline")
            }

            ForEach(Array(report.lines.enumerated()), id: \.offset) { index, line in
                Text(line)
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sidebar.profiles.report.line.\(index)")
            }
        }
        .padding(.vertical, 2)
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
