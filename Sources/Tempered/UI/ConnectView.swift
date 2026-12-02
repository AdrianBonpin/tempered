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
/// transports and Demo Mode — in that order.
///
/// ## Your Keyboard first, Demo one click away
///
/// The screen used to lead with a Demo card tall enough to name all three
/// personas, above the keyboard the person came to edit. Ticket 03 reversed that
/// and compacted the card: the real transports are the screen's first section,
/// and Demo is one line of copy and one button at the bottom, with the personas
/// behind a picker beside the button (`DemoCard`). The order is
/// `ConnectScreenLayout.sections`, not this file's own line order, so the value
/// the seam test asserts is the value that renders.
///
/// Both transport sections are live and honest. Bluetooth LE (ticket 17) scans
/// filtered on the Studio service, lists the keyboards it found by their advertised
/// name, and connects the one the user picks. USB serial (ticket 19) lists the
/// CDC-ACM ports macOS reports, by the product name the keyboard gives — with no
/// filter that could pick "the keyboard" for you, because the protocol speaks the
/// same Frames over any CDC-ACM port, so the section says so and lists them all.
///
/// ## The two things this screen says, and where it says them
///
/// **A lost link explains itself at the top.** A session that ends because the
/// cable came out or the radio went away comes back here, and the paragraph that
/// says why used to be printed *inside* the transport section, several hundred
/// points below the fold: the user's report was "No message — just kicked back to
/// connect". It now sits directly under the header (`linkFailureBanner`), with the
/// Reconnect button, in the same words the session produces.
///
/// **The permanent paragraphs are behind a "?"** (`TransportHelpButton`). The
/// owner's words: "too much text for the BLE and USB connection stuff… a question
/// mark button which will open a tooltip". What stayed on screen is what answers
/// without a click — the status pill, the action button, and the empty-state
/// sentence, which is the state explaining itself rather than decoration.
struct ConnectView: View {
    let session: EditorSession
    @Environment(\.temperTheme) private var theme

    /// The persona the demo card's picker is showing, by `DemoDeviceOption.id` —
    /// the picker's selection type, and the only demo state this view owns.
    @State private var demoPersonaID: String = DemoCard.default.selectionID

    /// Which transport's explanation is open, if any. One value rather than a
    /// flag per section, so two popovers cannot be open at once and the closed
    /// state has one spelling.
    @State private var openHelp: TransportHelp?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header

                // The rows the screen renders are the model's order, not a second
                // list kept in step by hand (`ConnectScreenLayout`).
                ForEach(ConnectScreenLayout.sections(hasLinkFailure: linkFailure != nil), id: \.self) { section in
                    sectionView(section)
                }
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

    /// The start in flight, named by what it is starting (`SessionStart.of`).
    ///
    /// The one reading of the session's phase this view binds to, so "a start is in
    /// flight" and "the DEMO is starting" cannot be confused again: the Demo card
    /// asks the second question, the transports ask the first.
    private var sessionStart: SessionStart? { SessionStart.of(session.phase) }

    /// A start of any kind is in flight — the transports' one-start-at-a-time rule,
    /// which the scan button, the keyboard rows, the Refresh button and Reconnect all
    /// obey. Not what the Demo card asks: a keyboard's start is not a demo start.
    private var isConnecting: Bool { sessionStart != nil }

    /// One row of the screen, as `ConnectScreenLayout` ordered it.
    @ViewBuilder
    private func sectionView(_ section: ConnectSection) -> some View {
        switch section {
        case .linkFailure: linkFailureBanner
        case .yourKeyboard: transports
        case .demo: demoCard
        }
    }

    /// The dropped or failed link of a **real** keyboard, when there is one.
    ///
    /// `failureMessage` alone is not enough to tell the two failures apart: a Demo
    /// Mode start that failed has no `reconnectTarget` (there is nothing to
    /// reconnect to), so the demo card explains it in place. A failure that has a
    /// target is a transport failure — a start that never became live, or a live
    /// session whose cable came out — and that is the one this screen owes an
    /// explanation for, at the top.
    private var linkFailure: (message: String, target: SessionLink)? {
        guard let message = session.failureMessage, let target = session.reconnectTarget else { return nil }
        return (message, target)
    }

    /// One more attempt at the keyboard that dropped. The session owns what an
    /// attempt does — this only picks the transport the failure named, which is
    /// why the button needs no state of its own.
    private func reconnect(to target: SessionLink) {
        Task {
            switch target {
            case .bluetooth(let keyboard): await session.connectBLE(keyboard)
            case .serial(let port): await session.connectSerial(port)
            }
        }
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

    // MARK: - A failure that has to be seen

    /// Why the session ended, and the way back in — at the top of the screen,
    /// where a user who was editing and is suddenly not is looking.
    ///
    /// The words are the session's own (`EditorSession.reportLinkLoss` and
    /// `describe(_:)`): this view does not rewrite them, and the ones about a
    /// pulled cable were verified on hardware over both transports. Nothing here
    /// reconnects by itself — the button is the only path back, deliberately.
    @ViewBuilder
    private var linkFailureBanner: some View {
        if let failure = linkFailure {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: TemperTypeScale.caption))
                        .foregroundStyle(theme.color(.accentMuted))
                        .accessibilityHidden(true)

                    Text(failure.message)
                        .temperCaption()
                        .foregroundStyle(theme.color(.text))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("connect.failure")
                }

                // The primary action of this state, so it carries the one accent
                // rather than the secondary pill: there is nothing else to do on
                // this screen until it is pressed.
                Button("Reconnect to \(failure.target.name)") {
                    reconnect(to: failure.target)
                }
                .buttonStyle(TemperPrimaryButtonStyle())
                .disabled(isConnecting)
                .accessibilityIdentifier("connect.reconnect")
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .temperPanel(fill: .surfaceRaised)
        }
    }

    // MARK: - Demo Mode

    /// The compact Demo card: one line of copy, one persona in a picker, one
    /// button.
    ///
    /// Everything it says and offers comes from `DemoCard` — the copy, the picker's
    /// personas, the button's title and enablement, and whether a demo start's
    /// failure is this card's to explain. The card names no persona of its own:
    /// that is what keeps the three-row list this ticket retired from growing
    /// back.
    private var demoCard: some View {
        let card = demoCardState

        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("DEMO MODE")
                    .temperMicro()
                    .foregroundStyle(theme.color(.accentMuted))
                    .tracking(0.8)
                    .accessibilityIdentifier(DemoCard.eyebrowIdentifier)

                Text(DemoCard.copy)
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    // VoiceOver reads the element's value, which is the whole
                    // sentence even where the line truncates.
                    .help(DemoCard.copy)
                    .accessibilityIdentifier(DemoCard.copyIdentifier)
            }

            HStack(spacing: 10) {
                // A `Picker` rather than three rows: the personas are still all
                // here, one click away, and the card stays a card. What each one
                // demonstrates lives in the tooltip (`DemoDeviceOption.detail`),
                // where the rows' second sentence used to be.
                Picker("Demo persona", selection: $demoPersonaID) {
                    ForEach(card.options) { option in
                        Text(option.title).tag(option.id)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                .disabled(!card.isEnabled)
                .accessibilityIdentifier(DemoCard.pickerIdentifier)
                .accessibilityLabel("Demo persona")
                .help(card.selection.detail)

                Button {
                    Task { await session.startDemo(card.selection) }
                } label: {
                    HStack(spacing: 8) {
                        if card.isStarting {
                            ProgressView()
                                .controlSize(.small)
                                .tint(theme.color(.text))
                        }
                        Text(card.actionTitle)
                    }
                }
                .buttonStyle(TemperPrimaryButtonStyle())
                .disabled(!card.isEnabled)
                .accessibilityIdentifier(DemoCard.actionIdentifier)

                Spacer(minLength: 0)
            }

            // A demo start that failed is explained here, in place: it has no
            // link to reconnect, and the banner at the top belongs to real
            // keyboards only (`DemoCard.forSession`).
            if let failure = card.failure {
                Text(failure)
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(DemoCard.errorIdentifier)
            }
        }
        .padding(16)
        .temperPanel()
    }

    /// The card's state, from the two facts that produce it: which persona the
    /// picker is showing, and the session's phase.
    private var demoCardState: DemoCard {
        DemoCard.forSession(
            selectionID: demoPersonaID,
            start: sessionStart,
            failureMessage: session.failureMessage,
            hasReconnectTarget: session.reconnectTarget != nil
        )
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
    ///
    /// What the section says in the open is the pill, the button and the state's
    /// own sentence; how it finds a keyboard lives behind the "?"
    /// (`TransportHelp.bluetooth`).
    private var bluetoothSection: some View {
        let discovery = session.discovery
        let help = TransportHelp.bluetooth

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: TemperTypeScale.emphasis))
                    .foregroundStyle(theme.color(.textMuted))
                    .frame(width: 20)
                    .accessibilityHidden(true)

                Text(help.title)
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
                .disabled(!discovery.canScan || isConnecting)
                .accessibilityIdentifier("connect.transport.ble.scan")

                TransportHelpButton(help: help, open: $openHelp)
            }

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
            .disabled(isConnecting)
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
    ///
    /// That explanation is behind the "?" (`TransportHelp.serial`); the pill, the
    /// buttons and the empty-state sentence stay in the open.
    private var serialSection: some View {
        let ports = session.serialPorts
        let help = TransportHelp.serial

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "cable.connector")
                    .font(.system(size: TemperTypeScale.emphasis))
                    .foregroundStyle(theme.color(.textMuted))
                    .frame(width: 20)
                    .accessibilityHidden(true)

                Text(help.title)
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
                .disabled(isConnecting)
                .accessibilityIdentifier("connect.transport.usb.refresh")

                TransportHelpButton(help: help, open: $openHelp)
            }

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
            .disabled(isConnecting)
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

/// What a transport's "?" explains, and the identifiers it explains it under.
///
/// These two paragraphs were printed under each section's header row, always. They
/// are true, and they were the bulk of the screen's text — the owner's report was
/// "too much text for the BLE and USB connection stuff, do you think we can
/// implement a way to just show on mouse click like a question mark button which
/// will open a tooltip?". So the paragraph moved behind a "?" per section, and
/// what a person needs **without** clicking stayed where it was:
///
/// - the status pill ("Not scanning", "Unavailable", "1 port") — the fact;
/// - the empty-state sentence ("No serial devices found…") — the state explaining
///   itself, which is the one thing a first run must say out loud;
/// - the actions themselves.
///
/// Pure values, no SwiftUI, so `TransportHelpTests` can pin which copy lives where
/// and the identifiers the UI suite asserts cannot drift away from the copy it
/// asserts.
enum TransportHelp: String, CaseIterable, Sendable {
    /// The radio's section (`session.discovery`).
    case bluetooth

    /// The cable's section (`session.serialPorts`).
    case serial

    /// The section's name, as its header row shows it.
    var title: String {
        switch self {
        case .bluetooth: "Bluetooth LE"
        case .serial: "USB serial"
        }
    }

    /// The fragment the section's accessibility identifiers are built from:
    /// `ble` and `usb`, the names the UI suite and the hardware verification used.
    /// Two spellings for one transport (the title says "Bluetooth LE", the
    /// identifier says `ble`) is worth one property rather than a literal per
    /// call site.
    var sectionID: String {
        switch self {
        case .bluetooth: "ble"
        case .serial: "usb"
        }
    }

    /// The "?" button's identifier.
    var helpIdentifier: String { "connect.transport.\(sectionID).help" }

    /// The explanation's identifier. It is deliberately the identifier the copy
    /// carried when it was printed in the section, so the words are asserted on
    /// the same element as before — it now lives inside the popover.
    var copyIdentifier: String { "connect.transport.\(sectionID).copy" }

    /// The "?" button's accessibility label. A glyph is not a name: without this
    /// VoiceOver reads "question mark, button", and a control whose only
    /// affordance is a drawn character is a mouse-only control wearing a border —
    /// ticket 22's anti-catalog.
    var helpLabel: String { "How \(title) works" }

    /// The hover tooltip. Short, and the same question the button asks.
    var helpTip: String { "Explain how \(title) lists keyboards" }

    /// The paragraph, in full — the copy that used to sit under the header row.
    var explanation: String {
        switch self {
        case .bluetooth:
            """
            Tempered lists only keyboards that speak ZMK Studio: it scans for the ZMK Studio \
            service, and it also asks macOS for Studio keyboards that are already connected to \
            this Mac — those advertise battery and HID only, so scanning alone would miss them. \
            Never every Bluetooth device nearby. The link is encrypted: pair the keyboard with \
            this Mac first, once, in System Settings › Bluetooth.
            """
        case .serial:
            """
            Tempered lists the CDC-ACM serial ports macOS reports, by the product name the keyboard \
            gives. Unlike Bluetooth there is nothing to filter on: the protocol speaks the same \
            messages over any CDC-ACM port, so the port is yours to pick — the one named after your \
            keyboard. The list refreshes itself, so plugging the cable in is enough.
            """
        }
    }
}

/// The "?" beside a transport section, and the popover it opens.
///
/// It is a real `Button` on purpose, not a drawn glyph with a tap gesture: a
/// button is what Full Keyboard Access can focus and Space or Return can press,
/// what VoiceOver announces by its `accessibilityLabel` ("How USB serial works")
/// rather than by its character, and what XCUITest can assert on. The popover it
/// opens carries its own Close button and is dismissed by Escape as well, so the
/// explanation can be read and put away without a mouse.
private struct TransportHelpButton: View {
    let help: TransportHelp
    @Binding var open: TransportHelp?

    private var isOpen: Binding<Bool> {
        Binding(
            get: { open == help },
            set: { open = $0 ? help : nil }
        )
    }

    var body: some View {
        Button {
            isOpen.wrappedValue.toggle()
        } label: {
            Text("?")
        }
        .buttonStyle(TemperHelpButtonStyle())
        .accessibilityIdentifier(help.helpIdentifier)
        .accessibilityLabel(help.helpLabel)
        .help(help.helpTip)
        .popover(isPresented: isOpen, arrowEdge: .bottom) {
            TransportHelpPopover(help: help) { isOpen.wrappedValue = false }
        }
    }
}

/// The explanation, in a popover: a fixed width so the paragraph wraps to the
/// same shape every time instead of being clipped by the arrow's anchor.
private struct TransportHelpPopover: View {
    @Environment(\.temperTheme) private var theme
    let help: TransportHelp
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(help.title)
                .temperBody()

            Text(help.explanation)
                .temperCaption()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(help.copyIdentifier)

            HStack(spacing: 0) {
                Spacer(minLength: 0)

                Button("Close", action: close)
                    .buttonStyle(TemperSecondaryButtonStyle())
                    // Escape closes it from the keyboard, exactly as clicking
                    // away closes it from the pointer.
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(help.copyIdentifier + ".close")
            }
        }
        .padding(14)
        .frame(width: 360, alignment: .leading)
        .background(theme.color(.surface))
    }
}

/// The "?" affordance: a 20pt capsule, one hairline, the app's smallest type.
/// No fill change on hover (the pointer's feedback is the tooltip and the cursor);
/// the pressed state moves the border to `borderHover`, which is how every other
/// control in the app says "pressed".
private struct TemperHelpButtonStyle: ButtonStyle {
    @Environment(\.temperTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(theme.font(.interface, size: TemperTypeScale.micro, weight: .semibold))
            .foregroundStyle(theme.color(configuration.isPressed ? .text : .textMuted))
            .frame(width: 20, height: 20)
            .background {
                Capsule().fill(theme.color(configuration.isPressed ? .surfaceRaised : .surface))
            }
            .overlay {
                Capsule().strokeBorder(
                    configuration.isPressed ? theme.color(.borderHover) : theme.color(.border),
                    lineWidth: TemperBorder.width
                )
            }
            .contentShape(Capsule())
            .animation(TemperMotion.curve(), value: configuration.isPressed)
    }
}

#Preview {
    ConnectView(session: EditorSession())
        .temperTheme()
        .frame(width: 880, height: 720)
}
