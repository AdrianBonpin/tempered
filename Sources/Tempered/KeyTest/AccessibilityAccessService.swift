import ApplicationServices
import Foundation

/// The one place Tempered talks to macOS about **Accessibility**.
///
/// The consent itself is a decision, and it lives in `AccessibilityConsent` with no
/// ApplicationServices import so every state can be proven without TCC. What is left here is
/// the two calls the operating system owns:
///
/// - `AXIsProcessTrusted()`, which only reads the trust bit and never prompts;
/// - `AXIsProcessTrustedWithOptions` with the prompt option, which is the only call in the
///   app that can raise the Accessibility dialog.
///
/// There are two surfaces that read the same consent — the Keyboard Test's capture bar and
/// the first-run flow — and they must not be two implementations of the platform call, for
/// the same reason they must not be two copies of the sentences (ADR 0006, ADR 0007).
///
/// Nothing here decides *when* to ask, and nothing here asks for an entitlement: Accessibility
/// is a user consent, and the entitlement set stays empty.
enum AccessibilityAccessService {
    /// macOS's trust bit, read without prompting.
    static func isTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    /// Shows macOS's Accessibility prompt if it still will, and returns the trust bit after
    /// the call. A recorded refusal is not re-prompted — the call returns `false` silently,
    /// which is why the surfaces offer a path to System Settings.
    @discardableResult
    static func request() -> Bool {
        // The option's key is `kAXTrustedCheckOptionPrompt`. It is written as the literal
        // because the SDK exposes it as a mutable global `CFString`, which Swift 6 refuses to
        // read from a concurrency-safe function; the string is its documented value.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }
}
