import SwiftUI

/// One sidebar section's heading, and — where the section has prose that explains *what it is* —
/// the ⓘ that keeps that prose one click away instead of in the list.
///
/// ## Why the copy moved
///
/// The owner's layout note: under **Profiles**, two paragraphs of explanation sat in the sidebar
/// and ate the rows' room. A section's list is for its rows; a paragraph about what a Profile is
/// belongs beside the heading that names Profiles, not above the first row.
///
/// So the sentence did not get shorter and it did not become a tooltip — a tooltip arrives late,
/// is invisible to a keyboard, and is never read by VoiceOver. It moved **verbatim**
/// (`EditorSidebarSection.info`, whose paragraphs are `ProfileSectionCopy`'s own strings) behind a
/// button in the heading: the ⓘ is Tab-reachable, Space-activatable and announced as "About the
/// Profiles section", and the paragraphs inside the popover are ordinary `Text` elements, so a
/// screen reader reads them exactly as it read them in the list. Nothing is hover-only.
///
/// The identifiers the paragraphs carried when they were drawn in the list (`sidebar.profiles.
/// empty.detail`, `sidebar.profiles.import.note`) travel with them, so the UI tests that assert
/// the sentences can still find them — one click deeper, which is where a person now finds them.
struct SidebarSectionHeader: View {
    /// The section this heading names.
    let section: EditorSidebarSection

    @Environment(\.temperTheme) private var theme
    @State private var isShowingInfo = false

    /// The popover's paragraph width, and its padding: a narrow column beside a sidebar, but wide
    /// enough that a 26-word sentence is four lines rather than six.
    private static let textWidth: Double = 300
    private static let inset: Double = 14

    var body: some View {
        HStack(spacing: 4) {
            Text(section.title)
                .temperMicro()
                .tracking(0.8)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("sidebar.section.\(section.rawValue)")

            if let info = section.info {
                infoButton(info)
            }

            Spacer(minLength: 0)
        }
    }

    /// The ⓘ: the section's prose, in a popover, under a button that says what it opens.
    private func infoButton(_ info: SidebarSectionInfo) -> some View {
        Button {
            isShowingInfo = true
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: TemperTypeScale.micro, weight: .semibold))
                .foregroundStyle(theme.color(.textMuted))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sidebar.section.\(section.rawValue).info")
        .accessibilityLabel(Text("About the \(section.title) section"))
        .accessibilityHint(Text("Opens \(info.paragraphs.count) paragraphs about what this section holds"))
        .help(info.title)
        .popover(isPresented: $isShowingInfo, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text(info.title)
                    .temperCaption()
                    .foregroundStyle(theme.color(.text))
                    .accessibilityAddTraits(.isHeader)

                ForEach(info.paragraphs) { paragraph in
                    Text(paragraph.text)
                        .temperMicro()
                        .foregroundStyle(theme.color(.textMuted))
                        .lineLimit(nil)
                        // The width is given to the *text*, not to the stack around it: a
                        // popover measures its content's ideal size, and a paragraph proposed an
                        // unbounded width is one long line that the frame then clips with an
                        // ellipsis. Given a width, it is the several lines it has always been.
                        .frame(width: Self.textWidth, alignment: .leading)
                        .accessibilityIdentifier(paragraph.id)
                }
            }
            .frame(width: Self.textWidth + 2 * Self.inset, alignment: .leading)
            .padding(Self.inset)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("sidebar.section.\(section.rawValue).info.content")
            .accessibilityLabel(Text(info.title))
        }
    }
}

#Preview {
    VStack(alignment: .leading, spacing: 12) {
        SidebarSectionHeader(section: .session)
        SidebarSectionHeader(section: .editor)
        SidebarSectionHeader(section: .profiles)
    }
    .padding()
    .frame(width: 240)
    .temperTheme()
}
