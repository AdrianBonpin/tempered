import AppKit
import SwiftUI

/// The app's icon, from the built product.
///
/// The icon is not redrawn here: `NSApp.applicationIconImage` is the bundle's own
/// icon (the asset catalog's `AppIcon`, compiled by `actool`), so the Dock, the
/// Finder and the connect screen cannot show three different pictures. The
/// fallbacks exist only so a stripped-down build degrades to a symbol rather than
/// to a blank rectangle — and `AppIconTests` fails if the real icon is missing.
struct AppIconView: View {
    var size: Double = 64

    var body: some View {
        Group {
            if let icon = AppIconView.bundledIcon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
            } else {
                Image(systemName: "keyboard")
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .accessibilityIdentifier("app.icon")
        .accessibilityLabel("Tempered icon")
    }

    /// The bundle's icon: AppKit's own idea of it first, then the resource by
    /// name, so a build without a running `NSApplication` still finds it.
    static var bundledIcon: NSImage? {
        NSApp?.applicationIconImage ?? NSImage(named: "AppIcon")
    }
}

/// The first-run screen: nothing is connected, so the app offers the two real
/// transports (which later tickets fill in) and Demo Mode.
///
/// The transport rows are present and honest rather than hidden: a first-run
/// visitor should learn that BLE and USB exist and are coming, not find a screen
/// with one button and no explanation. Neither row pretends to scan — there is no
/// scan behind them yet.
struct ConnectView: View {
    let session: EditorSession
    @Environment(\.temperTheme) private var theme
    @State private var demoOption: DemoDeviceOption = .temper

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                demoCard
                transports
            }
            .frame(maxWidth: 620, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.vertical, 22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var isStarting: Bool {
        if case .connecting = session.phase { return true }
        return false
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 18) {
            AppIconView(size: 56)

            VStack(alignment: .leading, spacing: 4) {
                Text(AppInfo.displayName)
                    .temperTitle()
                    .accessibilityIdentifier("app.title")

                Text(AppInfo.tagline)
                    .temperBody()
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("app.tagline")

                Text(AppInfo.versionLine())
                    .temperMicro()
                    .accessibilityIdentifier("app.version")
            }

            Spacer(minLength: 0)
        }
    }

    // MARK: - Demo Mode

    private var demoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("DEMO MODE")
                    .temperMicro()
                    .foregroundStyle(theme.color(.accentMuted))
                    .tracking(0.8)
                    .accessibilityIdentifier("connect.demo.eyebrow")

                Text("Edit a synthetic Temper")
                    .temperTitle()
                    .accessibilityIdentifier("connect.demo.title")

                Text(
                    """
                    A full editor session with no keyboard attached, against a Synthetic Device \
                    in this app. Every demo session carries a banner you cannot dismiss.
                    """
                )
                .temperCaption()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("connect.demo.copy")
            }

            VStack(spacing: 6) {
                ForEach(DemoDeviceOption.all) { candidate in
                    DemoOptionRow(
                        option: candidate,
                        isSelected: candidate == demoOption,
                        isDisabled: isStarting
                    ) {
                        demoOption = candidate
                    }
                }
            }

            HStack(spacing: 12) {
                Button {
                    Task { await session.startDemo(demoOption) }
                } label: {
                    HStack(spacing: 8) {
                        if isStarting {
                            ProgressView()
                                .controlSize(.small)
                                .tint(theme.color(.text))
                        }
                        Text(isStarting ? "Starting Demo Mode…" : "Enter Demo Mode")
                    }
                }
                .buttonStyle(TemperPrimaryButtonStyle())
                .disabled(isStarting)
                .accessibilityIdentifier("connect.demo.start")

                if case .failed(let message) = session.phase {
                    Text(message)
                        .temperCaption()
                        .foregroundStyle(theme.color(.textMuted))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("connect.demo.error")
                }
            }
        }
        .padding(16)
        .temperPanel()
    }

    // MARK: - Transports

    private var transports: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("YOUR KEYBOARD")
                .temperMicro()
                .tracking(0.8)
                .accessibilityIdentifier("connect.transports.header")

            TransportRow(
                symbolName: "antenna.radiowaves.left.and.right",
                title: "Bluetooth LE",
                status: "Not available yet",
                detail: "Scanning for a keyboard over an encrypted BLE link arrives in ticket 17. Tempered will not show a scan it cannot run.",
                identifier: "connect.transport.ble"
            )

            TransportRow(
                symbolName: "cable.connector",
                title: "USB serial",
                status: "Not available yet",
                detail: "Listing CDC-ACM ports and connecting over USB arrives in ticket 19.",
                identifier: "connect.transport.usb"
            )
        }
    }
}

/// One selectable demo persona. A radio row rather than a menu so the three
/// options and what each one demonstrates are visible at once.
private struct DemoOptionRow: View {
    @Environment(\.temperTheme) private var theme
    let option: DemoDeviceOption
    let isSelected: Bool
    let isDisabled: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: TemperTypeScale.body))
                    .foregroundStyle(theme.color(isSelected ? .accentMuted : .textMuted))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .temperBody()
                        .foregroundStyle(theme.color(.text))

                    Text(option.detail)
                        .temperCaption()
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
                    .fill(isSelected ? theme.color(.surfaceRaised) : theme.color(.surface))
            }
            .overlay {
                RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
                    .strokeBorder(
                        isSelected ? theme.color(.borderHover) : theme.color(.border),
                        lineWidth: TemperBorder.width
                    )
            }
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityIdentifier("connect.persona.\(option.id)")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .animation(TemperMotion.curve(), value: isSelected)
    }
}

/// One transport that a later ticket fills in. Present, disabled and explicit:
/// "not yet available" is the honest state, and it is visible rather than absent.
private struct TransportRow: View {
    @Environment(\.temperTheme) private var theme
    let symbolName: String
    let title: String
    let status: String
    let detail: String
    let identifier: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbolName)
                .font(.system(size: TemperTypeScale.emphasis))
                .foregroundStyle(theme.color(.textMuted))
                .frame(width: 20)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(title)
                        .temperBody()

                    Text(status)
                        .temperMicro()
                        .foregroundStyle(theme.color(.textMuted))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .overlay {
                            Capsule().strokeBorder(theme.color(.border), lineWidth: TemperBorder.width)
                        }
                        .accessibilityIdentifier("\(identifier).status")
                }

                Text(detail)
                    .temperCaption()
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            Button("Connect") {}
                .buttonStyle(TemperSecondaryButtonStyle())
                .disabled(true)
                .accessibilityIdentifier("\(identifier).connect")
        }
        .padding(10)
        .temperPanel(.panel)
    }
}

#Preview {
    ConnectView(session: EditorSession())
        .temperTheme()
        .frame(width: 880, height: 720)
}
