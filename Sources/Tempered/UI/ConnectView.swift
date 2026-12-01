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
/// transports and Demo Mode.
///
/// Both transport sections are present and honest. Bluetooth LE is live (ticket
/// 17): it scans filtered on the Studio service, lists the keyboards it found by
/// their advertised name, and connects the one the user picks. USB serial is still
/// a placeholder row (ticket 19) and says so rather than being invisible — a
/// first-run visitor should learn that both exist.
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

    /// Whether the last attempt was a real keyboard, so the connect screen can put
    /// the failure beside the BLE section instead of the Demo Mode card.
    private var isTransportFailure: Bool {
        session.failureMessage != nil && session.reconnectTarget != nil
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

                if case .failed(let message) = session.phase, !isTransportFailure {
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

            bluetoothSection

            TransportRow(
                symbolName: "cable.connector",
                title: "USB serial",
                status: "Not available yet",
                detail: "Listing CDC-ACM ports and connecting over USB arrives in ticket 19.",
                identifier: "connect.transport.usb"
            )
        }
    }

    /// Bluetooth LE: scan, the keyboards found by name, and what went wrong.
    ///
    /// Everything in here reads `session.discovery`, which owns the radio. The
    /// section never starts a scan on its own — a first run shows a button, not a
    /// Bluetooth permission prompt — and it degrades rather than lying when there
    /// is no radio, no permission, or no keyboard in range.
    private var bluetoothSection: some View {
        let discovery = session.discovery

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: TemperTypeScale.emphasis))
                    .foregroundStyle(theme.color(.textMuted))
                    .frame(width: 20)
                    .accessibilityHidden(true)

                Text("Bluetooth LE")
                    .temperBody()

                Text(bluetoothStatus(discovery))
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .overlay {
                        Capsule().strokeBorder(theme.color(.border), lineWidth: TemperBorder.width)
                    }
                    .accessibilityIdentifier("connect.transport.ble.status")

                Spacer(minLength: 0)

                Button(discovery.isScanning ? "Stop" : "Scan") {
                    discovery.toggleScan()
                }
                .buttonStyle(TemperSecondaryButtonStyle())
                .disabled(!discovery.canScan || isStarting)
                .accessibilityIdentifier("connect.transport.ble.scan")
            }

            Text(
                """
                Tempered lists only keyboards that speak ZMK Studio: it scans for the ZMK Studio \
                service, and it also asks macOS for Studio keyboards that are already connected to \
                this Mac — those advertise battery and HID only, so scanning alone would miss them. \
                Never every Bluetooth device nearby. The link is encrypted: pair the keyboard with \
                this Mac first, once, in System Settings › Bluetooth.
                """
            )
            .temperCaption()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("connect.transport.ble.copy")

            if let issue = bluetoothIssue(discovery) {
                Text(issue)
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("connect.transport.ble.issue")
            }

            if let connecting = session.connectingDevice {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(theme.color(.text))
                    Text("Connecting to \(connecting.name)…")
                        .temperCaption()
                }
                .accessibilityIdentifier("connect.transport.ble.connecting")
            }

            if let failure = session.failureMessage, isTransportFailure {
                VStack(alignment: .leading, spacing: 8) {
                    Text(failure)
                        .temperCaption()
                        .foregroundStyle(theme.color(.textMuted))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("connect.transport.ble.error")

                    if let target = session.reconnectTarget {
                        Button("Reconnect to \(target.name)") {
                            Task { await session.connectBLE(target) }
                        }
                        .buttonStyle(TemperSecondaryButtonStyle())
                        .disabled(isStarting)
                        .accessibilityIdentifier("connect.transport.ble.reconnect")
                    }
                }
            }

            if discovery.keyboards.isEmpty {
                Text(bluetoothEmptyCopy(discovery))
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("connect.transport.ble.empty")
            } else {
                VStack(spacing: 6) {
                    ForEach(discovery.keyboards) { keyboard in
                        keyboardRow(keyboard)
                    }
                }
            }
        }
        .padding(10)
        .temperPanel(.panel)
    }

    /// One keyboard, by its advertised name.
    private func keyboardRow(_ keyboard: BLEKeyboard) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "keyboard")
                .font(.system(size: TemperTypeScale.body))
                .foregroundStyle(theme.color(.textMuted))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(keyboard.name)
                    .temperBody()
                    .accessibilityIdentifier("connect.transport.ble.keyboard.\(keyboard.id.uuidString)")

                Text(keyboard.hasAdvertisedName ? "Reported by the keyboard" : "No name reported")
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
            }

            Spacer(minLength: 0)

            Button("Connect") {
                Task { await session.connectBLE(keyboard) }
            }
            .buttonStyle(TemperSecondaryButtonStyle())
            .disabled(isStarting)
            .accessibilityIdentifier("connect.transport.ble.connect.\(keyboard.id.uuidString)")
        }
        .padding(8)
        .temperPanel()
    }

    private func bluetoothStatus(_ discovery: BLEKeyboardDiscovery) -> String {
        switch discovery.state {
        case .idle: "Not scanning"
        case .scanning: "Scanning…"
        case .unavailable: "Unavailable"
        case .failed: "Failed"
        }
    }

    /// The radio's own complaint, or a scan that could not start. `nil` when
    /// everything is fine, so the section stays quiet.
    private func bluetoothIssue(_ discovery: BLEKeyboardDiscovery) -> String? {
        switch discovery.state {
        case .unavailable(let availability): availability.issue
        case .failed(let message): message
        case .idle, .scanning: nil
        }
    }

    private func bluetoothEmptyCopy(_ discovery: BLEKeyboardDiscovery) -> String {
        switch discovery.state {
        case .scanning:
            "Looking for a keyboard that speaks ZMK Studio…"
        case .idle:
            "No keyboards listed yet. Press Scan; the keyboard must be switched on and paired with this Mac."
        case .unavailable:
            "Bluetooth cannot scan right now, so no keyboard can be found."
        case .failed:
            "The scan could not start."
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
