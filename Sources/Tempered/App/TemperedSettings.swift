import Foundation
import SwiftUI

/// Where a preference is remembered between launches — the one seam the Settings
/// pane's state crosses.
///
/// A preference is not a document: it is one value, chosen on a pane, read by
/// every window. That is what `UserDefaults` is for, and it keeps the app's
/// *data* (Profiles, under Application Support) and its *settings* apart, which
/// is the same split macOS itself makes.
///
/// It is a protocol so the store can be swapped for a test's own: the unit test
/// that proves a choice survives a relaunch builds the real
/// `UserDefaultsPreferenceStore` over a throwaway suite, and a preview that must
/// not touch this Mac's preferences builds an in-memory one. Nothing reads a file
/// either way, which is what keeps the app-hosted test bundle inside AGENTS.md's
/// rule that no test reads the checkout.
protocol PreferenceStore: Sendable {
    /// The stored string, or `nil` when nothing has been written under `key`.
    func string(forKey key: String) -> String?

    /// Stores `value`, or removes the key when it is `nil`.
    func set(_ value: String?, forKey key: String)
}

/// The store the app ships: the bundle's own `UserDefaults` domain.
///
/// `@unchecked Sendable` for its one stored property: `UserDefaults` is documented
/// as thread-safe and is not annotated `Sendable` by the SDK, so the conformance is
/// this type's promise rather than a derived one. Nothing here does anything but
/// read and write one key.
struct UserDefaultsPreferenceStore: PreferenceStore, @unchecked Sendable {
    let defaults: UserDefaults

    func string(forKey key: String) -> String? { defaults.string(forKey: key) }

    func set(_ value: String?, forKey key: String) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}

/// A store that forgets when its owner does — for previews, and for the tests that
/// assert a default on a first run without writing anywhere at all.
final class InMemoryPreferenceStore: PreferenceStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String]

    init(_ values: [String: String] = [:]) {
        self.values = values
    }

    func string(forKey key: String) -> String? {
        lock.withLock { values[key] }
    }

    func set(_ value: String?, forKey key: String) {
        lock.withLock {
            if let value {
                values[key] = value
            } else {
                values.removeValue(forKey: key)
            }
        }
    }
}

/// The app's preferences: the settings scene's state, and the only place a
/// preference is read from or written to.
///
/// v2 has exactly **one** preference — which convention the label layer spells
/// modifiers in (`ModifierDisplay`) — and the spec is explicit that nothing else
/// joins it. That is why this type is one property and not a bag: a second
/// preference is a decision with a ticket, not a field to add.
///
/// `@Observable` so the pane and the windows that render labels are one source of
/// truth: the pane writes `modifierDisplay`, the observation re-renders the
/// environment value at the window's root, and every surface that names a
/// modifier redraws from it. Persistence happens on the same write — there is no
/// "Apply" button and nothing to remember to save.
@Observable
final class TemperedSettings {
    /// The key this preference is stored under. Deliberately spelled out rather
    /// than derived from the property's name: the key is the persisted contract,
    /// and a rename in Swift must not silently orphan a stored choice.
    static let modifierDisplayKey = "modifierDisplay"

    /// The UI-test suite the app's own UI runs use, so a suite can never change
    /// this Mac's (or a developer's) real preference, and a previous run cannot
    /// leave the next one in a convention it did not ask for.
    static let uiTestSuite = "com.adrianbonpin.tempered.uitest"

    private let store: any PreferenceStore

    /// Which spelling a modifier takes on every surface: the Settings pane's one
    /// preference. Writing it persists it immediately.
    ///
    /// A stored value this build cannot read — a raw value from a future or a
    /// hand-edited plist — reads as the app's default rather than as a blank
    /// pane: an unreadable preference is an unset one.
    var modifierDisplay: ModifierDisplay {
        didSet {
            guard modifierDisplay != oldValue else { return }
            store.set(modifierDisplay.rawValue, forKey: Self.modifierDisplayKey)
        }
    }

    /// The settings this store already holds.
    init(store: any PreferenceStore = UserDefaultsPreferenceStore(defaults: .standard)) {
        self.store = store
        modifierDisplay = ModifierDisplay(
            rawValue: store.string(forKey: Self.modifierDisplayKey) ?? ""
        ) ?? .appDefault
    }

    /// The settings a launch uses.
    ///
    /// An ordinary launch reads and writes the app's own preferences. A UI-test
    /// launch gets a domain of its own, cleared as it starts: the suite drives the
    /// real Settings pane, so it has to be able to change the preference — and it
    /// must never be this Mac's, nor inherit a convention an interrupted run left
    /// behind. Persistence across relaunches is proved where it belongs, in
    /// `TemperedSettingsTests`, over a store two instances share.
    ///
    /// The gate is the **validated persona** (`UITestLaunch.demoOption`), not the raw
    /// `--ui-test-demo` argument: an argument naming a persona this build does not have
    /// starts nothing (`ProfileStore.app` demands the same validated option before it
    /// honours a test directory), so a launch that shows the connect screen must not be
    /// handed a UI test's preferences.
    ///
    /// It fails **closed**. A suite `UserDefaults(suiteName:)` refuses to create is an
    /// in-memory store: a test launch then writes preference changes nowhere they survive,
    /// which is the wrong way to be wrong, rather than falling back to `.standard` and
    /// writing over this Mac's real choice.
    static func forLaunch(arguments: [String] = ProcessInfo.processInfo.arguments) -> TemperedSettings {
        guard UITestLaunch.demoOption(arguments: arguments) != nil else {
            return TemperedSettings()
        }
        guard let defaults = UserDefaults(suiteName: uiTestSuite) else {
            return TemperedSettings(store: InMemoryPreferenceStore())
        }
        defaults.removePersistentDomain(forName: uiTestSuite)
        return TemperedSettings(store: UserDefaultsPreferenceStore(defaults: defaults))
    }
}

// MARK: - The environment's copy of the choice

private struct ModifierDisplayKey: EnvironmentKey {
    /// The app's own default, so a view rendered outside the app's root — a
    /// preview, a test — spells modifiers the way a first run does.
    static let defaultValue: ModifierDisplay = .appDefault
}

extension EnvironmentValues {
    /// The modifier convention the label layer renders in — injected once at the
    /// window's root from `TemperedSettings`, and read by every surface that names
    /// a modifier. Nothing constructs its own.
    var modifierDisplay: ModifierDisplay {
        get { self[ModifierDisplayKey.self] }
        set { self[ModifierDisplayKey.self] = newValue }
    }
}
