import SwiftUI

/// The sidebar's third section: the Profiles this app keeps, the actions that add one (from
/// the keyboard, or from a file), and the ones each row offers.
///
/// It renders `ProfilesModel`'s four states, `ProfileApplyModel`'s report and
/// `ProfileFileReport` — an empty list explains itself and points at "Save current state as
/// Profile…", a store that could not be read says so by name, a save in flight is visible, and a
/// row shows the profile's colour, its icon and its title beside its **Apply** verb.
///
/// ## What a row's Apply does
///
/// The whole validated path is `ProfileApplyModel`'s: offline structural validation, the full
/// document checked against the connected keyboard, Import's applier, then the Unsaved Changes
/// flow — nothing here decides any of it, and nothing here writes the keyboard. What this view
/// owns is the three things a view has to own: when the click is offered, the confirmation when
/// the keyboard holds unsaved changes, and the reload a landed apply owes every route.
///
/// ## What a row's Manage does
///
/// Since ticket 12 each row also carries `ProfileManageButton`, a popover that renames,
/// re-icons, re-colours, duplicates and deletes **that** profile — never a free-form icon or
/// colour picker, and never a write to the keyboard.
///
/// ## The two file verbs
///
/// Since ticket 14 the section also offers "Import…", beside the save action, and "Export…", on
/// each row: the two verbs that work on a *file* rather than on the keyboard in front of you.
/// They live here because this is where the list is, and the list exists only inside a session
/// (spec, [Amendment 1](../../../docs/superpowers/specs/2026-12-02-tempered-v2.md#amendments)):
/// importing a file with no keyboard connected was the original promise, and it was amended
/// rather than built. Under the import action sits the sentence that keeps the structural
/// check honest (`ProfileSectionCopy.importNote`): the file was checked against itself, and the
/// check against a keyboard happens when the Profile is applied.
///
/// So the view itself implements none of the verbs: applying is `ProfileApplyModel`'s, managing
/// is the popover's, and the file verbs are `ProfilesModel`'s. A row's actions are composed rather
/// than owned — `ProfileRowView` draws the manage button, the apply button and the export button
/// as three affordances in one trailing group, so no ticket's verb replaces another's, and it is
/// there (not here) that the group is revealed, kept on one line, and degraded to a `⋯` menu when
/// the sidebar cannot hold it.
struct ProfilesSection: View {
    let profiles: ProfilesModel
    let session: EditorSession

    /// The apply path's model: what is running, what it reported, and the confirmation that
    /// licenses an apply over unsaved changes. `@State` rather than a parameter because it is
    /// this section's own — an apply cannot outlive the list that names the profile it applies.
    @State private var applying = ProfileApplyModel()

    @Environment(\.temperTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            content
        }
        .listRowSeparator(.hidden)
        // The confirmation is the model's state, so the control that raises it and the
        // question on screen cannot disagree. Cancel is the role that leaves nothing behind.
        .alert(
            applying.confirmation?.title ?? "",
            isPresented: Binding(
                get: { applying.isConfirming },
                set: { isPresented in
                    if !isPresented { applying.dismissConfirmation() }
                }
            )
        ) {
            Button(ProfileApplyCopy.confirmLabel) {
                confirmApply()
            }
            .accessibilityIdentifier("sidebar.profiles.apply.confirm")

            Button(ProfileApplyCopy.cancelLabel, role: .cancel) {
                applying.dismissConfirmation()
            }
            .accessibilityIdentifier("sidebar.profiles.apply.cancel")
        } message: {
            Text(applying.confirmation?.detail ?? "")
        }
    }

    @ViewBuilder
    private var content: some View {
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

            if applying.isApplying {
                applyingRow
            } else if let report = applying.report {
                reportRow(report)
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

    /// One stored profile: its colour, its icon, its title — and its verbs, in `ProfileRowView`,
    /// which is where the row's own state and its no-wrap rule live.
    private func row(_ profile: Profile) -> some View {
        ProfileRowView(
            profile: profile,
            session: session,
            profiles: profiles,
            applying: applying,
            availability: ProfileApplyAvailability(session: session, applying: applying),
            onApply: apply,
            onExport: export
        )
    }

    /// The row's **Apply**, as a click path: the Unsaved Changes question first, then the
    /// validated write.
    ///
    /// A clean keyboard applies on the click; one with unsaved changes gets a confirmation that
    /// names what the Profile would replace, and `confirmApply` finishes the job when the person
    /// says yes.
    private func apply(_ profile: Profile) {
        // The verb is disabled when it cannot run, and this is the same answer for the paths that
        // are not a click on that button — the row's `⋯` menu and its VoiceOver actions.
        guard ProfileApplyAvailability(session: session, applying: applying).isAvailable else { return }
        let unsaved = session.unsavedChanges.isClean ? nil : session.unsavedChanges.summary
        guard applying.requestApply(profile, overUnsavedChanges: unsaved) else { return }
        run(profile)
    }

    /// The row's **Export**, as a click path: the Profile written out as a settings file.
    private func export(_ profile: Profile) {
        Task { await profiles.export(profile) }
    }

    /// The one action that fills the list. Disabled — with the reason in its tooltip — when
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

    /// **Import…**: a settings file becomes a Profile in the list.
    ///
    /// Offered whenever the store is readable — a store this build could not read is never
    /// written over, so the button is disabled there and its tooltip says why
    /// (`ProfileSectionCopy.importHelp`). The verb sits in this section because the list does,
    /// and the section exists only inside a session (spec, Amendment 1); the file is checked
    /// against itself here, and against a keyboard when the Profile is applied.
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

    /// **The sentence this ticket cannot leave unsaid**, under the action it qualifies: an
    /// imported file has been checked against itself, and the check against a keyboard is the
    /// apply. It is always on screen with the action, not only in a tooltip, because a tooltip
    /// is not where a person decides whether to trust a file.
    private var importNoteRow: some View {
        Text(ProfileSectionCopy.importNote)
            .temperMicro()
            .foregroundStyle(theme.color(.textMuted))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 1)
            .accessibilityIdentifier("sidebar.profiles.import.note")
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

    // MARK: - The apply, in flight and reported

    /// An apply on the wire. A several-hundred-write Profile is a visible state, not an
    /// assumption — and the row names which Profile is running.
    private var applyingRow: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini)
            Text("\(ProfileApplyCopy.applying) \(applying.applyingTitle ?? "")")
                .temperMicro()
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(theme.color(.textMuted))
        }
        .padding(.vertical, 2)
        .accessibilityIdentifier("sidebar.profiles.apply.inflight")
    }

    /// What the last apply did: the outcome in its own words, every refusal against the item it
    /// is about, and the sentences a person needs — where a foreign Profile came from, that the
    /// writes are in RAM, and that an apply is not one undoable step.
    ///
    /// It stays until it is dismissed or the next apply starts, so a report is never a flash a
    /// person can miss.
    private func reportRow(_ report: ProfileApplyReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(report.headline)
                .temperCaption()
                .foregroundStyle(theme.color(report.verdict == .refused ? .text : .accentMuted))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("sidebar.profiles.apply.headline")

            ForEach(Array(report.lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sidebar.profiles.apply.line")
            }

            Button("Dismiss") {
                applying.dismissReport()
            }
            .buttonStyle(.borderless)
            .controlSize(.mini)
            .accessibilityIdentifier("sidebar.profiles.apply.dismiss")
        }
        .padding(.vertical, 2)
        .listRowSeparator(.hidden)
    }

    // MARK: - Running the apply

    /// Applies the Profile the click named. The caller has already decided that a click may
    /// apply now (either the keyboard was clean, or the person confirmed).
    private func run(_ profile: Profile) {
        guard let client = session.studioClient else { return }
        Task {
            let didChange = await applying.apply(
                profile,
                using: client,
                deviceName: session.deviceName
            )
            // Every route's document is stale after an apply's writes — the same fact a
            // connect, an unlock, a discard and an Import publish.
            if didChange { session.documentStateDidChange() }
        }
    }

    /// The confirmation's yes: the same path, through the Profile the confirmation named.
    private func confirmApply() {
        guard let client = session.studioClient else { return }
        Task {
            let didChange = await applying.confirm(
                using: client,
                deviceName: session.deviceName
            )
            if didChange { session.documentStateDidChange() }
        }
    }
}
