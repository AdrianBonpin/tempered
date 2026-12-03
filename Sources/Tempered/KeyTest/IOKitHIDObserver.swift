import Foundation
import IOKit
import IOKit.hid

/// The real HID observer: the registry, `IOHIDDevice` and the run loop — and nothing that
/// decides anything.
///
/// Everything interesting about observing a keyboard lives in the pure types beside this
/// file: which interface belongs to the session's keyboard (`HIDScoping`), whether the
/// permission is there (`InputMonitoringConsent`), what a seized device means
/// (`KeyTestCaptureDecision`), which keycaps glow (`KeyTestGlow`) and which layer is on
/// (`KeyTestLayerChoice`). What is left here is what the operating system requires: ask
/// macOS for Input Monitoring, walk the registry for HID devices, open the ones the join
/// chose **observer-only**, and fold `IOHIDValue` reports into the set of usages currently
/// down.
///
/// Two decisions about this class are deliberate:
///
/// - **It never seizes.** `IOHIDDeviceOpen` is called with `0`, and there is no option for
///   `kIOHIDOptionsTypeSeizeDevice` anywhere in the app. A device another app holds
///   exclusively comes back as `kIOReturnExclusiveAccess`, which is reported rather than
///   fought with (ADR 0004).
/// - **It never asks for permission except when asked to.** `checkAccess()` is
///   `IOHIDCheckAccess`, which does not prompt; `requestAccess()` is
///   `IOHIDRequestAccess`, and it is called once, by the consent card, while the surface
///   is open.
///
/// The state it keeps is minimal and mechanical: the opened devices, the last value of each
/// keyboard-array element (so a release can be diffed), and the usages currently down per
/// device. Nothing here looks at a keymap.
@MainActor
final class IOKitHIDObserver: HIDObserverDriving {
    /// Events for `KeyboardTestModel`.
    nonisolated let events: AsyncStream<HIDObserverEvent>

    private let inbox: AsyncStream<HIDObserverEvent>.Continuation

    /// The interfaces opened for observation, by IORegistry entry id.
    private var devices: [UInt64: IOHIDDevice] = [:]

    /// The usages currently down on each opened interface.
    private var pressedByDevice: [UInt64: Set<KeyTestUsage>] = [:]

    /// The last value of each keyboard-array element, keyed by interface and element
    /// cookie: an array element reports the usage in its slot, and a release arrives as the
    /// same slot reporting 0 — which only means something next to what it said before.
    private var arrayValues: [String: UInt32] = [:]

    /// Whether the interfaces being observed are candidates awaiting a confirmation press.
    private var isConfirming = false

    /// Whether a candidate has already confirmed itself.
    private var confirmedInterface: UInt64?

    init() {
        (events, inbox) = AsyncStream.makeStream(of: HIDObserverEvent.self)
    }

    // MARK: - Input Monitoring

    /// `IOHIDCheckAccess` — a pre-flight that never prompts.
    func checkAccess() {
        inbox.yield(.access(Self.access()))
    }

    /// `IOHIDRequestAccess` — the only call in Tempered that can raise the consent prompt.
    ///
    /// Called by the consent card and nowhere else: asking at launch would be permission
    /// without context, which the spec forbids outright.
    func requestAccess() {
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        inbox.yield(.access(Self.access()))
    }

    /// macOS's current answer, as the pure layer's three states.
    private static func access() -> InputMonitoringAccess {
        // The platform call is shared with the first-run flow, so the two surfaces can
        // never read the same consent differently (`InputMonitoringAccessService`).
        InputMonitoringAccessService.current()
    }

    // MARK: - The registry

    /// Every HID device the registry holds, as the facts the join is decided from.
    ///
    /// A query rather than a stream, like the serial listing: IOKit publishes a
    /// notification for a device arriving or leaving, but the surface only needs the answer
    /// once, before it opens anything.
    func listInterfaces() {
        guard let matching = IOServiceMatching(Self.hidDeviceClass) else {
            inbox.yield(.failed("macOS did not answer the HID device query."))
            return
        }

        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            inbox.yield(.failed("macOS could not enumerate HID devices, so the keyboard cannot be told apart from any other."))
            return
        }
        defer { IOObjectRelease(iterator) }

        var descriptions: [HIDDeviceDescription] = []
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }
            if let description = Self.description(of: service) {
                descriptions.append(description)
            }
        }
        inbox.yield(.interfaces(descriptions))
    }

    /// One registry node's facts, or `nil` when it has no entry id to address it by.
    private static func description(of service: io_registry_entry_t) -> HIDDeviceDescription? {
        var registryID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(service, &registryID) == KERN_SUCCESS else { return nil }

        return HIDDeviceDescription(
            registryID: registryID,
            productName: string(of: service, Self.productKey),
            vendorID: uint32(of: service, Self.vendorIDKey),
            productID: uint32(of: service, Self.productIDKey),
            locationID: uint32(of: service, Self.locationIDKey),
            transport: string(of: service, Self.transportKey),
            primaryUsagePage: uint32(of: service, Self.primaryUsagePageKey),
            primaryUsage: uint32(of: service, Self.primaryUsageKey)
        )
    }

    // MARK: - Observing

    /// Opens `interfaces` observer-only and starts folding reports into pressed usages.
    ///
    /// The result of each open is folded by `KeyTestCaptureDecision` — so "seized" and "not
    /// permitted" are decided in a tested type rather than here — and reported as one
    /// `.capture`.
    func observe(_ interfaces: [HIDDeviceDescription], confirming: Bool) {
        closeInterfaces()
        isConfirming = confirming
        confirmedInterface = nil

        var outcomes: [HIDOpenOutcome] = []
        var opened: [(id: UInt64, name: String)] = []

        for description in interfaces {
            guard let device = Self.createDevice(registryID: description.registryID) else {
                outcomes.append(.failed(code: kIOReturnNoDevice))
                continue
            }

            // Register before opening, so the first report cannot be missed.
            IOHIDDeviceRegisterInputValueCallback(
                device,
                Self.inputValueCallback,
                Unmanaged.passUnretained(self).toOpaque()
            )
            IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)

            let result = IOHIDDeviceOpen(device, 0)
            let outcome = HIDOpenOutcome(returnCode: result)
            outcomes.append(outcome)

            switch outcome {
            case .opened:
                devices[description.registryID] = device
                pressedByDevice[description.registryID] = []
                opened.append((description.registryID, description.displayName))
            default:
                IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            }
        }

        inbox.yield(
            .capture(KeyTestCaptureDecision.resolve(outcomes: outcomes, deviceName: opened.first?.name))
        )
    }

    /// Stops observing and releases every interface.
    func stop() {
        closeInterfaces()
        inbox.yield(.capture(.idle))
        inbox.yield(.pressed([]))
    }

    private func closeInterfaces() {
        for device in devices.values {
            IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDDeviceClose(device, 0)
        }
        devices.removeAll()
        pressedByDevice.removeAll()
        arrayValues.removeAll()
    }

    /// Creates a HID device for one registry entry, or `nil` when the entry is gone (a cable
    /// pulled between the listing and the open).
    ///
    /// The entry is addressed by its **registry entry id** — `IORegistryEntryIDMatching` is
    /// what that id is for — so the same interface that was listed is the one opened, and a
    /// second keyboard of the identical model cannot be picked up by accident.
    private static func createDevice(registryID: UInt64) -> IOHIDDevice? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IORegistryEntryIDMatching(registryID), &iterator)
            == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }

        let service = IOIteratorNext(iterator)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IOHIDDeviceCreate(kCFAllocatorDefault, service)
    }

    // MARK: - Reports

    /// One `IOHIDValue`, folded into the set of usages down.
    ///
    /// Two element shapes matter, and they are read differently because the HID
    /// specification makes them different:
    ///
    /// - an **array** element (a boot keyboard's six-key array, and any NKRO bitmap slice)
    ///   reports the *usage* in the value, and a release arrives as the same slot reporting
    ///   0 — so the previous value is what says which usage was released;
    /// - a **variable** element (a modifier bit, a consumer usage, a single button) reports
    ///   1 while pressed and 0 while released, and its own usage is the one to add or
    ///   remove.
    private func handle(_ value: IOHIDValue, from sender: UnsafeMutableRawPointer?) {
        guard let sender else { return }
        let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
        guard let registryID = devices.first(where: { CFEqual($0.value, device) })?.key else { return }
        guard var held = pressedByDevice[registryID] else { return }

        let element = IOHIDValueGetElement(value)
        let usagePage = UInt32(IOHIDElementGetUsagePage(element))
        let usage = UInt32(IOHIDElementGetUsage(element))
        let integer = IOHIDValueGetIntegerValue(value)
        let elementType = IOHIDElementGetType(element)
        let isArray = elementType == kIOHIDElementTypeInput_ScanCodes
            || elementType == kIOHIDElementTypeInput_Misc

        if isArray {
            let key = "\(registryID).\(IOHIDElementGetCookie(element))"
            let previous = arrayValues[key] ?? 0
            if previous != 0, previous != UInt32(truncatingIfNeeded: integer) {
                held.remove(KeyTestUsage(page: usagePage, id: previous))
            }
            if integer > 0 {
                held.insert(KeyTestUsage(page: usagePage, id: UInt32(truncatingIfNeeded: integer)))
            }
            arrayValues[key] = UInt32(truncatingIfNeeded: integer)
        } else {
            let pressed = KeyTestUsage(page: usagePage, id: usage)
            if integer != 0 {
                held.insert(pressed)
            } else {
                held.remove(pressed)
            }
        }

        pressedByDevice[registryID] = held
        publish()
    }

    /// Hands the merged set to the model, and settles a confirmation if one is pending.
    private func publish() {
        let merged = pressedByDevice.values.reduce(into: Set<KeyTestUsage>()) { $0.formUnion($1) }

        if isConfirming, confirmedInterface == nil {
            // The first interface to report a keystroke is the keyboard being tested: the
            // press is the confirmation, and the remaining candidates are dropped.
            if let first = pressedByDevice.first(where: { !$0.value.isEmpty })?.key {
                confirmedInterface = first
                inbox.yield(.confirmed(first))
                return
            }
        }

        let ordered = Self.ordered(merged)
        inbox.yield(.pressed(ordered))
    }

    /// Pressed usages in a stable order — the order a sentence lists them in, and the order
    /// the surface resolves them in — because a `Set` has none.
    private static func ordered(_ usages: Set<KeyTestUsage>) -> [KeyTestUsage] {
        usages.sorted { left, right in
            left.page == right.page ? left.id < right.id : left.page < right.page
        }
    }

    /// The C callback. It runs on the main run loop, where the devices are scheduled, and it
    /// does nothing but hand the value to the observer.
    ///
    /// The two C values are carried in `Report` so the hop into the main actor is stated
    /// rather than assumed: the isolation is real — `IOHIDDeviceScheduleWithRunLoop` put
    /// every device on the main run loop, and that is the run loop this callback runs on —
    /// and `Report` is where that reasoning is written down once.
    private static let inputValueCallback: IOHIDValueCallback = { context, _, sender, value in
        guard let context else { return }
        let observer = Unmanaged<IOKitHIDObserver>.fromOpaque(context).takeUnretainedValue()
        let report = Report(value: value, sender: sender)
        MainActor.assumeIsolated {
            observer.handle(report.value, from: report.sender)
        }
    }

    /// One input report on its way from the run loop to the observer: the CF value and the
    /// device it came from, carried together so the hand-off is one value.
    private struct Report: @unchecked Sendable {
        let value: IOHIDValue
        let sender: UnsafeMutableRawPointer?
    }

    // MARK: - Registry properties

    /// The class macOS publishes a HID interface as.
    private static let hidDeviceClass = kIOHIDDeviceKey

    /// `kIOHIDProductKey` — what the device calls itself.
    private static let productKey = "Product"

    /// `kIOHIDVendorIDKey`.
    private static let vendorIDKey = "VendorID"

    /// `kIOHIDProductIDKey`.
    private static let productIDKey = "ProductID"

    /// `kIOHIDLocationIDKey` — which USB port the device is on, and the USB join's first fact.
    private static let locationIDKey = "LocationID"

    /// `kIOHIDTransportKey` — `USB`, `Bluetooth`, `BluetoothLowEnergy`, `Virtual`. The
    /// Bluetooth join's only scoping fact, carried raw so the decision stays in
    /// `HIDDeviceDescription.isBluetooth` rather than here.
    private static let transportKey = "Transport"

    /// `kIOHIDPrimaryUsagePageKey`.
    private static let primaryUsagePageKey = "PrimaryUsagePage"

    /// `kIOHIDPrimaryUsageKey`.
    private static let primaryUsageKey = "PrimaryUsage"

    private static func property(of service: io_registry_entry_t, _ key: String) -> Any? {
        guard let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0) else {
            return nil
        }
        return value.takeRetainedValue()
    }

    private static func string(of service: io_registry_entry_t, _ key: String) -> String? {
        property(of: service, key) as? String
    }

    private static func uint32(of service: io_registry_entry_t, _ key: String) -> UInt32? {
        guard let number = property(of: service, key) as? NSNumber else { return nil }
        return UInt32(truncatingIfNeeded: number.uint64Value)
    }
}
