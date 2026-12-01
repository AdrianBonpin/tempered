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
/// Both transport sections are live and honest. Bluetooth LE (ticket 17) scans
/// filtered on the Studio service, lists the keyboards it found by their advertised
/// name, and connects the one the user picks. USB serial (ticket 19) lists the
/// CDC-ACM ports macOS reports, by the product name the keyboard gives — with no
/// filter that could pick "the keyboard" for you, because the protocol speaks the
/// same Frames over any CDC-ACM port, so the section says so and lists them all.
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
        // The serial section looks for a cable on appearance, because nothing
        // about enumerating the IORegistry needs consent, and it re-looks while it
        // is on screen so a cable plugged in afterwards still appears. Looking
        // stops when the screen does: a shell has no use for a port list.
        .onAppear { session.serialPorts.start() }
        .onDisappear { session.serialPorts.stop() }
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

            serialSection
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

            if let connecting = session.connectingDevice, case .bluetooth = connecting {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(theme.color(.text))
                    Text("Connecting to \(connecting.name)…")
                        .temperCaption()
                }
                .accessibilityIdentifier("connect.transport.ble.connecting")
            }

            if let failure = session.failureMessage,
               case .bluetooth(let target)? = session.reconnectTarget {
                VStack(alignment: .leading, spacing: 8) {
                    Text(failure)
                        .temperCaption()
                        .foregroundStyle(theme.color(.textMuted))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("connect.transport.ble.error")

                    Button("Reconnect to \(target.name)") {
                        Task { await session.connectBLE(target) }
                    }
                    .buttonStyle(TemperSecondaryButtonStyle())
                    .disabled(isStarting)
                    .accessibilityIdentifier("connect.transport.ble.reconnect")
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

    // MARK: - USB serial

    /// USB serial: the CDC-ACM ports macOS reports, by product name.
    ///
    /// This section has no equivalent of the BLE scan filter, and says so instead
    /// of pretending: ZMK Studio carries the same Frames over any CDC-ACM port and
    /// the protocol has no way to recognise a keyboard from a cable, so the choice
    /// of port is the user's. What it does do is refuse to list the serial ports
    /// macOS makes for itself — the Bluetooth modem port, the debug console — since
    /// those are not keyboards and a Connect button on one can only fail.
    private var serialSection: some View {
        let ports = session.serialPorts

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "cable.connector")
                    .font(.system(size: TemperTypeScale.emphasis))
                    .foregroundStyle(theme.color(.textMuted))
                    .frame(width: 20)
                    .accessibilityHidden(true)

                Text("USB serial")
                    .temperBody()

                Text(serialStatus(ports))
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .overlay {
                        Capsule().strokeBorder(theme.color(.border), lineWidth: TemperBorder.width)
                    }
                    .accessibilityIdentifier("connect.transport.usb.status")

                Spacer(minLength: 0)

                Button("Refresh") {
                    ports.start()
                }
                .buttonStyle(TemperSecondaryButtonStyle())
                .disabled(isStarting)
                .accessibilityIdentifier("connect.transport.usb.refresh")
            }

            Text(
                """
                Tempered lists the CDC-ACM serial ports macOS reports, by the product name the keyboard \
                gives. Unlike Bluetooth there is nothing to filter on: the protocol speaks the same \
                messages over any CDC-ACM port, so the port is yours to pick — the one named after your \
                keyboard. The list refreshes itself, so plugging the cable in is enough.
                """
            )
            .temperCaption()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("connect.transport.usb.copy")

            if case .failed(let message) = ports.state {
                Text(message)
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("connect.transport.usb.issue")
            }

            if let connecting = session.connectingDevice, case .serial = connecting {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(theme.color(.text))
                    Text("Connecting to \(connecting.name)…")
                        .temperCaption()
                }
                .accessibilityIdentifier("connect.transport.usb.connecting")
            }

            if let failure = session.failureMessage,
               case .serial(let port)? = session.reconnectTarget {
                VStack(alignment: .leading, spacing: 8) {
                    Text(failure)
                        .temperCaption()
                        .foregroundStyle(theme.color(.textMuted))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("connect.transport.usb.error")

                    Button("Reconnect to \(port.name)") {
                        Task { await session.connectSerial(port) }
                    }
                    .buttonStyle(TemperSecondaryButtonStyle())
                    .disabled(isStarting)
                    .accessibilityIdentifier("connect.transport.usb.reconnect")
                }
            }

            if ports.isEmpty {
                Text(serialEmptyCopy(ports))
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("connect.transport.usb.empty")
            } else {
                VStack(spacing: 6) {
                    ForEach(ports.ports) { port in
                        serialPortRow(port)
                    }
                }
            }
        }
        .padding(10)
        .temperPanel(.panel)
    }

    /// One port, by the product name the keyboard gives.
    private func serialPortRow(_ port: SerialPort) -> some View {
        let identifier = SerialPortFilter.nodeName(of: port.devicePath)

        return HStack(spacing: 10) {
            Image(systemName: "keyboard")
                .font(.system(size: TemperTypeScale.body))
                .foregroundStyle(theme.color(.textMuted))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(port.name)
                    .temperBody()
                    .accessibilityIdentifier("connect.transport.usb.port.\(identifier)")

                Text(port.hasProductName ? port.devicePath : "No product name reported")
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
            }

            Spacer(minLength: 0)

            Button("Connect") {
                Task { await session.connectSerial(port) }
            }
            .buttonStyle(TemperSecondaryButtonStyle())
            .disabled(isStarting)
            .accessibilityIdentifier("connect.transport.usb.connect.\(identifier)")
        }
        .padding(8)
        .temperPanel()
    }

    private func serialStatus(_ ports: SerialPortDiscovery) -> String {
        switch ports.state {
        case .idle: "Not listed yet"
        case .listing: "Listing…"
        case .listed: ports.isEmpty ? "No ports" : "\(ports.ports.count) port\(ports.ports.count == 1 ? "" : "s")"
        case .failed: "Failed"
        }
    }

    private func serialEmptyCopy(_ ports: SerialPortDiscovery) -> String {
        switch ports.state {
        case .idle, .listing:
            "Looking for a keyboard on the end of a USB cable…"
        case .listed:
            "No serial devices found. Plug the keyboard in with a USB data cable; macOS names the port after the keyboard."
        case .failed:
            "macOS did not report any serial devices, so none can be listed."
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

#Preview {
    ConnectView(session: EditorSession())
        .temperTheme()
        .frame(width: 880, height: 720)
}
