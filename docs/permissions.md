# First run, and the two permissions

Tempered asks for nothing it does not use, and **both permissions are optional** —
every surface except the ones named below works without them.

The first run walks through them once, and you can come back any time from
**Settings → Permissions** (`⌘,`). Nothing is requested at launch by the app
itself, and there is no entitlement behind either: they are macOS consents you can
revoke in System Settings at any moment, and the Settings pane shows their live
state rather than a remembered guess. The decision behind that flow is
[ADR 0006](adr/0006-first-run-permission-onboarding.md).

| Permission | What it powers | Without it |
| --- | --- | --- |
| **Input Monitoring** | the [Keyboard Test](keyboard-test.md) — macOS delivers the keystrokes of the keyboard you are testing, and the matching keycap lights up | everything else works; the test says the permission is off instead of watching nothing |
| **Accessibility** | **capture** in the Keyboard Test — while capture is on, keystrokes are held back before they reach the app behind the window | the test still lights every key you press, but the keys also type into whatever is behind the window |

## Two things to know before you grant the second one

**Capture is global for as long as it is on.** macOS reports no per-keyboard
attribution for an event tap, so while capture is on it holds keys back from
**every** keyboard on the Mac, not only the one being tested. The surface says so
in its own words, beside the name of the keyboard under test.

**It is on only while the Keyboard Test is in front.** Capture ends when you click
away, close the test, end the session, quit the app, when macOS disables the tap,
or when you press **⌃⌥⌘⎋** — that chord is always passed through.

Tempered never seizes a device. See
[ADR 0007](adr/0007-keyboard-test-capture.md) for the decision, and
[the Keyboard Test](keyboard-test.md) for the full behaviour.
