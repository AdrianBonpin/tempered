@preconcurrency import CoreFoundation
import CoreGraphics
import Foundation

/// The one place Tempered installs a **keyboard event tap** — and the only production file
/// that imports Core Graphics for it (`scripts/lint.sh` fails if a second one appears).
///
/// The tap is how capture works: it sits in front of the focused application and swallows
/// keyboard events, so a key pressed for the Keyboard Test does not also type into whatever is
/// behind the window. It is a `CGEvent.tapCreate(.cgSessionEventTap, .defaultTap)` tap, not a
/// seized HID device (ADR 0007): nothing is taken from the person, and the IOKit observer keeps
/// reading upstream, so the canvas still lights every press.
///
/// ## Why the session tap and not `kCGHIDEventTap`
///
/// The ticket's table names `kCGHIDEventTap` as the conceptual location, but a *modifying* HID
/// tap needs root, which Tempered will not ask for. `.cgSessionEventTap` is the closest point a
/// process with the Accessibility consent may modify: it is ahead of every application in the
/// login session, which is what "the app behind the window receives nothing" requires.
///
/// ## The escape cannot be swallowed
///
/// Two things are never swallowed, and both are reported to the machine:
///
/// - **⌃⌥⌘⎋** is let through and reported as `.escapeChord`, so a person can release capture
///   without typing (ADR 0007);
/// - **a tap macOS disabled** (`kCGEventTapDisabledByTimeout` / `ByUserInput`) is reported as
///   `.disabledBySystem` and *not* silently re-enabled — a tap that re-arms itself can trap
///   someone in a keyboard that types nowhere.
///
/// The tap callback runs on its own thread's run loop, never the main actor, so a slow
/// keypress consumer cannot delay the app; `install()` and `stop()` do their work off the
/// main actor too, and the model shows an in-flight state while they do.
final class CoreGraphicsEventTap: KeyboardEventTapDriving, @unchecked Sendable {
    let events: AsyncStream<KeyboardEventTapEvent>
    private let continuation: AsyncStream<KeyboardEventTapEvent>.Continuation

    /// Everything the callback and the installer share. One lock, held only for a few loads
    /// and stores: the callback runs on every keypress, so it must never wait on I/O.
    private struct State {
        var tap: CFMachPort?
        var runLoop: CFRunLoop?
        var isActive = false
        var isChordHeld = false
    }

    private let lock = NSLock()
    private var state = State()

    init() {
        (events, continuation) = AsyncStream.makeStream(of: KeyboardEventTapEvent.self)
    }

    deinit {
        // A tap outliving its model would swallow keys with nobody to stop it. `stop()` cannot
        // be awaited here, so the release is synchronous: disable, invalidate, stop the loop.
        release()
        continuation.finish()
    }

    func install() async {
        let driver = self
        await Task.detached(priority: .userInitiated) {
            driver.start()
        }.value
    }

    func stop() async {
        let driver = self
        await Task.detached(priority: .userInitiated) {
            driver.release()
        }.value
    }

    // MARK: - Installing and releasing

    private func start() {
        lock.lock()
        let alreadyInstalled = state.tap != nil
        lock.unlock()
        if alreadyInstalled {
            continuation.yield(.installed)
            return
        }

        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
            | CGEventMask(1 << CGEventType.keyUp.rawValue)
            | CGEventMask(1 << CGEventType.flagsChanged.rawValue)

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: keyboardEventTapCallback,
            userInfo: userInfo
        ) else {
            continuation.yield(.failed(reason: AccessibilityConsent.settingsPath))
            return
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            continuation.yield(.failed(reason: "macOS created the tap but no run-loop source for it"))
            return
        }

        lock.lock()
        state.tap = tap
        state.isActive = true
        state.isChordHeld = false
        lock.unlock()

        let driver = self
        let thread = Thread {
            // The tap's run loop is this thread's own. It is the only thread that reads
            // keyboard events, so the main actor is never in the delivery path.
            let runLoop = CFRunLoopGetCurrent()

            driver.lock.lock()
            let stillActive = driver.state.isActive && driver.state.tap != nil
            if stillActive { driver.state.runLoop = runLoop }
            driver.lock.unlock()
            // A stop that landed before the thread got here has already invalidated the
            // tap; this thread then has nothing to run and must not start a loop for it.
            guard stillActive else { return }

            CFRunLoopAddSource(runLoop, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            driver.continuation.yield(.installed)
            CFRunLoopRun()
        }
        thread.name = "Tempered keyboard capture"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func release() {
        lock.lock()
        let tap = state.tap
        let runLoop = state.runLoop
        state.tap = nil
        state.runLoop = nil
        state.isActive = false
        state.isChordHeld = false
        lock.unlock()

        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoop {
            CFRunLoopStop(runLoop)
            CFRunLoopWakeUp(runLoop)
        }
    }

    /// Stops swallowing without releasing the driver, for the system-disabled path: the
    /// machine is told, and the model then calls `stop()`.
    private func cease() {
        lock.lock()
        state.isActive = false
        state.isChordHeld = false
        lock.unlock()
    }

    // MARK: - The callback

    /// Called on the tap's thread for every keyboard event, and for the two system-disabled
    /// notices. A non-nil return passes the event on; `nil` swallows it.
    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        lock.lock()
        let active = state.isActive
        lock.unlock()
        guard active else { return Unmanaged.passUnretained(event) }

        switch type {
        case .tapDisabledByTimeout:
            cease()
            continuation.yield(.disabledBySystem(reason: "macOS disabled the event tap after a timeout"))
            return Unmanaged.passUnretained(event)

        case .tapDisabledByUserInput:
            cease()
            continuation.yield(.disabledBySystem(reason: "macOS disabled the event tap after user input"))
            return Unmanaged.passUnretained(event)

        default:
            break
        }

        let keycode = event.getIntegerValueField(.keyboardEventKeycode)
        let isEscape = keycode == 53
        let flags = event.flags
        let chordFlags = [CGEventFlags.maskControl, .maskAlternate, .maskCommand]
        let hasChordFlags = chordFlags.allSatisfy { flags.contains($0) }
        let chordDown = isEscape && hasChordFlags

        lock.lock()
        let wasHeld = state.isChordHeld
        if type == .keyUp, isEscape {
            // The chord ends when Escape is released, even if the modifier flags are still
            // reported on the key-up — otherwise a single chord would leave every later
            // key passing through while the surface still claimed capture was on.
            state.isChordHeld = false
        } else if chordDown {
            state.isChordHeld = true
        }
        lock.unlock()

        if chordDown && !wasHeld {
            // Report once per press, and let the event itself through: the chord is the one
            // thing Tempered promises never to swallow.
            continuation.yield(.escapeChord)
            return Unmanaged.passUnretained(event)
        }
        if wasHeld {
            // The chord's own key-up and anything pressed while it is held pass through too,
            // so no modifier is left logically down in the app behind the window.
            return Unmanaged.passUnretained(event)
        }

        // Every other keyboard event is held back from the focused application. The observer
        // reads upstream of this point, so the canvas still sees it.
        return nil
    }
}

/// The C callback: it captures nothing, and finds the driver through the `userInfo` pointer
/// `start()` handed to `CGEvent.tapCreate`.
private func keyboardEventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let driver = Unmanaged<CoreGraphicsEventTap>.fromOpaque(userInfo).takeUnretainedValue()
    return driver.handle(type: type, event: event)
}
