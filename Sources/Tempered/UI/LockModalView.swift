import SwiftUI

/// The locked-keyboard modal: non-dismissable on purpose.
///
/// The spec's constraint is "lock-gated editing: no write is offered while
/// locked; lock state and the `studio_unlock` instruction are always visible".
/// A dismissable dialog would put the instruction behind a click the user can
/// make without reading it, so the sheet stays until the keyboard itself says it
/// is unlocked. Its binding therefore has no setter that can close it:
/// `.interactiveDismissDisabled(true)` covers the Esc key and a click outside,
/// and the read-only binding covers everything else.
///
/// The wording is honest in both directions: on real hardware `studio_unlock` is
/// a key the user presses, and Demo Mode is the one place Tempered can perform
/// that gesture — because the keyboard is in the app.
struct LockModalView: View {
    @Environment(\.temperTheme) private var theme
    let session: EditorSession
    @State private var isPerformingGesture = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "lock.fill")
                    .font(.system(size: TemperTypeScale.emphasis))
                    .foregroundStyle(theme.color(.accentMuted))
                    .accessibilityHidden(true)

                Text("Editing is paused: this keyboard is locked")
                    .temperTitle()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("lock.modal.title")
            }

            Text(
                """
                ZMK Studio refuses every write until the keyboard itself is unlocked. You \
                unlock it on the keyboard: press the key bound to the studio_unlock behaviour, \
                which your keymap holds — usually on a layer you reach by holding a key. It is a \
                physical gesture, and no software can do it for you at a distance.
                """
            )
            .temperBody()
            .foregroundStyle(theme.color(.textMuted))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("lock.modal.explanation")

            HStack(spacing: 8) {
                Text("&studio_unlock")
                    .temperTechnical(size: TemperTypeScale.body)
                    .foregroundStyle(theme.color(.accentMuted))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background {
                        RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
                            .fill(theme.color(.surfaceRaised))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
                            .strokeBorder(theme.color(.border), lineWidth: TemperBorder.width)
                    }
                    .accessibilityIdentifier("lock.modal.behaviour")

                Text("The behaviour your keyboard is waiting for.")
                    .temperCaption()
            }

            if session.isDemo {
                VStack(alignment: .leading, spacing: 8) {
                    Text(
                        """
                        In Demo Mode there is no keyboard to press, so Tempered can perform that \
                        gesture on the Synthetic Device for you. That is the only difference — on \
                        your own keyboard, you press the key.
                        """
                    )
                    .temperCaption()
                    .fixedSize(horizontal: false, vertical: true)

                    Button {
                        isPerformingGesture = true
                        Task {
                            await session.runSyntheticUnlock()
                            isPerformingGesture = false
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if isPerformingGesture {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(theme.color(.text))
                            }
                            Text("Press studio_unlock for me (synthetic)")
                        }
                    }
                    .buttonStyle(TemperPrimaryButtonStyle())
                    .disabled(isPerformingGesture)
                    .accessibilityIdentifier("lock.unlock.gesture")
                }
            } else {
                Text("Unlock your keyboard, and this window closes by itself.")
                    .temperCaption()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("lock.modal.hardware-note")
            }

            TemperRule()

            Text(
                """
                Tempered re-checks the lock as soon as the keyboard announces a change, and — while the \
                keyboard is locked — asks it again about once a second. Either way the answer is the \
                keyboard's, never Tempered's guess, and a write is refused locally whenever the lock \
                state is unknown, so nothing is sent to a keyboard that would reject it.
                """
            )
            .temperMicro()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("lock.modal.footnote")
        }
        .padding(24)
        .frame(width: 460, alignment: .leading)
        .temperGlass()
        .padding(24)
        .background(theme.color(.canvas).ignoresSafeArea())
        .interactiveDismissDisabled(true)
    }
}

#Preview {
    LockModalView(session: EditorSession())
        .temperTheme()
}
