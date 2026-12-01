# 17: BLE connect end-to-end through the shell

**What to build:** A real keyboard connects over the air: the connect screen lists BLE keyboards by name with the scan filtered on the Studio service, picking one negotiates the encrypted link, writes respect the negotiated MTU, indications are confirmed one at a time, the handshake and Capability Probes run — and a dropped link surfaces with reconnect offered.

**Type:** feature

**Blocked by:** 05, 08

**Seams:** Scripted handshake tests ride seam 2; real CoreBluetooth is that seam's stated miss — verified manually against real hardware.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/15
**Tracker state:** in_progress
**Status:** in_review

- [x] A scanning ZMK keyboard appears by name in the connect screen and connects
- [x] The handshake completes — device info, lock state, Capability Probes — and routes enable per probe results
- [x] Writes stay within ATT_MTU−3; responses via indications are confirmed before the next is expected
- [x] A link drop surfaces as a visible error with reconnect offered; the app never hangs
- [ ] Manual verification against a real Temper (or any Studio-enabled ZMK board) is recorded in the ticket — **not performed: no hardware advertising**. See [Manual hardware verification](#manual-hardware-verification-not-performed).

## What landed

**The transport is three layers, and only the bottom one is CoreBluetooth.**

| Layer | Type | What it decides |
| --- | --- | --- |
| Radio adapter | `CoreBluetoothDriver`, `BLETransport` | Nothing: scan, connect, discover the characteristic, chunk writes, confirm indications, report a drop |
| Decisions | `BLEChunking`, `IndicationSequencer`, `BLEScanFilter`, `BLEKeyboardList`, `BLEFailureMapping`, `BLEReconnectPolicy`, `BLEAvailability` | Everything: MTU arithmetic, indication ordering, what is a keyboard, what a failure offers |
| Session | `BLEKeyboardDiscovery`, `EditorSession` | Scan bookkeeping, then the same handshake Demo Mode runs |

The seam is `BLEDriving` (`BLEKeyboardDiscovery` never sees a `CBPeripheral`) and
`BLEKeyboardLinking` (`EditorSession` never sees CoreBluetooth at all). Both are
faked in the unit tests, which is why every decision above is proven without a
radio.

**Writes.** `BLETransport` asks the peripheral for its write length (CoreBluetooth
reports `ATT_MTU − 3` directly), splits the Frame with `BLEChunking.chunks(of:writePayloadSize:)`,
and writes each chunk `.withResponse`, awaiting its acknowledgement before queueing
the next. `ATTMaximumTransmissionUnit.writePayloadSize(mtu:)` is the arithmetic, and
the spec floor (23 → 20 bytes) is the fallback when the OS declines to say.

**Indications.** `peripheral(_:didUpdateValueFor:error:)` applies the bytes
synchronously inside the delegate callback and confirms before returning — which is
exactly when CoreBluetooth sends the ATT confirmation — so the next indication
cannot be released while the previous is unhandled. `IndicationSequencer` keeps the
accounting and reports an arrival while one is still unconfirmed as a failed link
instead of delivering a reply that may be out of order.

**The deferred-probe gap is closed.** A locked keyboard answers `UNLOCK_REQUIRED`
to both Capability Probes (they are secured handlers), so `StudioClient` records
them as `.unprobed` and lists them in `ProbedCapabilities.deferredUntilUnlock`.
Nothing used to call `probeDeferredCapabilities()`, so a real locked Temper would
have kept Combos and Behaviours at "Not confirmed" for the whole session.
`EditorSession` now watches the lock-state stream and, on `.unlocked`, settles the
deferral — the same path for a real keyboard and Demo Mode, because both connect
through one `begin(transport:demo:keyboard:closeLink:)`.

Demo Mode does *not* exercise the deferral: `.lockedTemper`'s gate is `.writesOnly`,
which answers reads while locked, so nothing is deferred and the settle is a no-op.
The path is proven by unit tests against the **faithful** fixture
(`SyntheticDevicePersona.faithfulLockedTemper`, whose gate is the firmware's
`.securedHandlers`). No faithful-locked demo persona was added: it would change the
persona set the UI tests and ticket 08's copy are written against, and the fixture
already exists in the test target.

**A dropped link.** `StudioClient` finishes its event streams when the transport
dies, so `EditorSession`'s lock observer ending while the session is live is the
drop signal — no per-transport plumbing, and ticket 19's USB link gets it for free.
The session is ended, the sentence is on the connect screen's BLE section, and a
**Reconnect** button appears for the keyboard that dropped. Nothing reconnects on
its own: `BLEReconnectPolicy` returns what to *offer*, and every offer needs a
click.

**Entitlements: no change was needed.** CoreBluetooth on a non-sandboxed,
hardened-runtime app is gated by TCC (`kTCCServiceBluetoothAlways`), which is
satisfied by `NSBluetoothAlwaysUsageDescription` in the Info.plist — added via
`INFOPLIST_KEY_NSBluetoothAlwaysUsageDescription` in `project.yml`.
`com.apple.security.device.bluetooth` is a *sandbox* entitlement and is meaningless
without App Sandbox, which Tempered does not use. `Signing/Tempered.entitlements`
therefore stays an empty dict, `scripts/verify-release.sh`'s allow-list stays
empty, and a Developer-ID signed Release build still passes the verifier (log
below). The reasoning is written into both files rather than left implicit.

Evidence (this machine, arm64):

    APPLE_SIGNING_IDENTITY="Developer ID Application: Adrian Alfred Bonpin (RYYQYRYY9T)" \
        ./scripts/release.sh --skip-notarize --arch arm64
    …
    entitlements: none (minimal verified set: empty)
    verify-release: PASS — 2 artifact(s) Developer ID signed (arm64)

and the signed artifact's `Info.plist` carries the usage description
(`/usr/libexec/PlistBuddy -c "Print :NSBluetoothAlwaysUsageDescription" …/Tempered.app/Contents/Info.plist`).
`--skip-notarize` is used only because there is no App Store Connect key here;
the pipeline refuses to notarize without one rather than downgrading, so
notarization itself is unchecked on this machine.

## Verification record

**Unit tests — `./scripts/check.sh`, 273 tests, 0 failures** (196 before this
ticket; the new ones are in `BLEChunkingTests` 13, `BLEIndicationSequencerTests` 6,
`BLEScanFilterTests` 15, `BLELinkFailureTests` 15, `BLEKeyboardDiscoveryTests` 14,
`BLESessionConnectTests` 14):

| Criterion | Proven by |
| --- | --- |
| 1. Listed by name, and connects | `BLEKeyboardDiscoveryTests.testAScanListsOnlyStudioKeyboardsByTheirAdvertisedName`, `BLEScanFilterTests` (name, non-Studio ignored, unconnectable ignored, dedupe, ordering), `BLESessionConnectTests.testChoosingAKeyboardByNameConnectsIt`; scan-state truth: `testARadioThatComesBackResumesTheScanThatWasAskedFor`, `testARadioThatComesBackDoesNotStartAScanThatWasStopped` |
| 2. Handshake and routes per probe | `BLESessionConnectTests.testTheHandshakeReportsDeviceInfoLockStateAndProbedCapabilities`, `testAKeyboardWithoutTheForkClosesTheForkOnlyRoutes`, `testALockedKeyboardStillConnectsAndDefersItsForkProbes`, `testAfterTheUnlockTheDeferredProbesSettleAndTheRoutesOpen`, `testSettlingDeferredProbesIsIdempotent` |
| 3. ATT_MTU−3 writes; indications confirmed in order | `BLEChunkingTests` (all 13: several MTUs, larger-than-MTU, exact multiple, empty, zero limit, real encoded Frame), `BLEIndicationSequencerTests` (all 6) |
| 4. Drop is visible, reconnect offered, no hang | `BLESessionConnectTests.testADroppedLinkIsAVisibleFailureWithReconnectOffered`, `testTheAppNeverReconnectsOnItsOwn`, `testReconnectingAfterADropRunsTheWholeHandshakeAgain`, `testAConnectRefusalExplainsItselfAndStillOffersTheKeyboard`, `testAFailedHandshakeEndsTheSessionVisiblyAndOffersReconnect` |

**UI tests — `./scripts/ui-test.sh`, 7 tests, 0 failures**, including the updated
ticket-08 first-launch test: the BLE section says "Not scanning", offers an enabled
**Scan**, says the scan is filtered on the ZMK Studio service, and says no keyboard
has been listed yet — rather than the old "Not available yet" placeholder.

**In the running app (Xcode Debug build, no keyboard in range).** The connect
screen renders the BLE section as intended: status "Not scanning", a disabled-looking
nothing, the encryption/pairing copy, and "No keyboards listed yet. Press Scan; the
keyboard must be switched on and paired with this Mac." Pressing **Scan** moved the
status to "Scanning…" and the empty copy to "Looking for a keyboard that speaks ZMK
Studio…", the button to **Stop**, and it ran for 20+ seconds without a hang, a crash
or an `issue` line — so the radio was available and authorised. No keyboard was
found.

## Manual hardware verification: NOT PERFORMED

**Status: not performed — no hardware advertising.** The machine's Bluetooth radio
is present and on (`Broadcom BCM_4388`, CoreBluetooth authorised), and a ZMK
keyboard is paired in System Settings (`RanTemper`, vendor `0x1D50`), but it was
**not connected or advertising** during a filtered scan: 20 seconds of scanning on
the Studio service listed nothing. Criterion 5 is therefore open, and no transcript
is claimed.

A human with the keyboard awake completes it in five minutes:

1. Wake the Temper and make sure it is not connected to another host; pair it with
   the Mac once (System Settings › Bluetooth) — the Studio characteristic requires
   an encrypted link, so an unpaired attempt is refused with the pairing sentence.
2. Build and launch: `./scripts/check.sh`, then open the app.
3. Press **Scan** in the Bluetooth LE section. The keyboard must appear **by its
   advertised name** within a few seconds. A nearby non-Studio keyboard (or a mouse)
   must not appear — that is the filter.
4. Press **Connect** on that row. Expect the shell within a second: the keyboard's
   `get_device_info` name in the sidebar, a lock indicator, and Combos/Behaviours
   enabled on a Temper.
5. If the keyboard booted locked: the unlock modal appears; press the key bound to
   `&studio_unlock`. **The deferred probes settle on that announcement** — Combos
   and Behaviours must open without connecting again.
6. Switch the keyboard off mid-session. Expect the connect screen with "The link to
   <name> was lost…" and a **Reconnect** button; the app must not hang or reconnect
   by itself. Switch it back on and press Reconnect.
7. Record the outcome here (date, keyboard, firmware revision, and what each step
   did).
