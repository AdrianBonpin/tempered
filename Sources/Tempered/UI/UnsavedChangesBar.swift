import SwiftUI

/// The Unsaved Changes bar: the session's statement that the keyboard's RAM is
/// ahead of its NVS, and the two verbs that resolve it.
///
/// It is a strip in the shell — above the split view, under the demo banner —
/// rather than a control in a route, because unsaved changes belong to the
/// *keyboard*, not to whichever route happens to be on screen: an edit made on the
/// Keymap canvas is still unsaved after a trip to Combos, and a Save in the Combos
/// pane would otherwise be a control the user cannot find. It appears when the
/// keyboard announces changes and disappears when it announces they are stored
/// (`UnsavedChanges`: the notification is the only source), so it is never a
/// claim about what the app did, only about what the keyboard said.
///
/// Both verbs are on it whenever changes exist — the spec's "Save and Discard
/// Unsaved Changes visible whenever changes exist" — and Discard goes through a
/// confirm that names the subsystems it drops (`UnsavedChanges.discardWarning`),
/// because it is destructive and cannot be undone.
///
/// Nothing here performs protocol work: `session.saveUnsavedChanges()` and
/// `session.discardUnsavedChanges()` are `await`ed on the session, which awaits
/// the client's actor. The in-flight state is published by `UnsavedChanges`, so a
/// save in progress is visible rather than assumed.
struct UnsavedChangesBar: View {
    @Environment(\.temperTheme) private var theme
    let session: EditorSession

    /// Whether the discard confirm is on screen. A local `@State` because it is
    /// this view's question, not the session's: the session only knows about the
    /// quit/disconnect question (`EditorSession.pendingEnding`), which outlives any
    /// one view.
    @State private var isConfirmingDiscard = false

    private var changes: UnsavedChanges { session.unsavedChanges }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(theme.color(.accent))
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)

            Text("Unsaved Changes")
                .temperMicro()
                .foregroundStyle(theme.color(.accentMuted))
                .tracking(0.8)
                .accessibilityIdentifier("unsaved.indicator")

            Text(changes.summary)
                .temperCaption()
                .foregroundStyle(theme.color(.text))
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityIdentifier("unsaved.summary")
                // The bar is one strip tall, so the summary truncates on a narrow
                // window; the tooltip and the element's value both carry it whole.
                .help(changes.summary)

            Text("· in the keyboard's RAM, not its NVS")
                .temperMicro()
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityIdentifier("unsaved.detail")
                .help("These changes are in the keyboard's RAM, not its NVS, so they will not survive a power cycle until they are saved.")

            Spacer(minLength: 8)

            // An in-flight save or discard is a visible state, not an assumption
            // (spec: "the UI never blocks on RPC I/O; in-flight writes are visibly
            // in flight").
            if changes.isBusy {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text(changes.isSaving ? "Saving…" : "Discarding…")
                        .temperMicro()
                        .foregroundStyle(theme.color(.textMuted))
                }
                .accessibilityIdentifier("unsaved.inflight")
            }

            if let failure = changes.failure {
                Text(failure)
                    .temperMicro()
                    .foregroundStyle(theme.color(.text))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("unsaved.failure")
            }

            Button("Save") {
                Task { await session.saveUnsavedChanges() }
            }
            .buttonStyle(TemperPrimaryButtonStyle())
            .keyboardShortcut("s", modifiers: .command)
            .disabled(changes.isBusy)
            .accessibilityIdentifier("unsaved.save")
            .help("Write the changes to the keyboard's NVS, where they survive a power cycle (⌘S)")

            Button("Discard") {
                isConfirmingDiscard = true
            }
            .buttonStyle(TemperSecondaryButtonStyle())
            .disabled(changes.isBusy)
            .accessibilityIdentifier("unsaved.discard")
            .help("Reload the settings the keyboard has stored in NVS, dropping the RAM-only edits")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.color(.surfaceRaised))
        .overlay(alignment: .bottom) { TemperRule() }
        .alert(UnsavedChanges.discardTitle, isPresented: $isConfirmingDiscard) {
            Button(UnsavedChanges.discardConfirmLabel, role: .destructive) {
                Task { await session.discardUnsavedChanges() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(changes.discardWarning)
        }
    }
}

#Preview {
    UnsavedChangesBar(session: EditorSession())
        .temperTheme()
        .frame(width: 900)
}
