# 17: BLE connect end-to-end through the shell

**What to build:** A real keyboard connects over the air: the connect screen lists BLE keyboards by name with the scan filtered on the Studio service, picking one negotiates the encrypted link, writes respect the negotiated MTU, indications are confirmed one at a time, the handshake and Capability Probes run — and a dropped link surfaces with reconnect offered.

**Type:** feature

**Blocked by:** 05, 08

**Seams:** Scripted handshake tests ride seam 2; real CoreBluetooth is that seam's stated miss — verified manually against real hardware.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/15
**Tracker state:** in_progress
**Status:** in_review

- [ ] A scanning ZMK keyboard appears by name in the connect screen and connects — **FAILED on the real radio**: a connected ZMK keyboard does not advertise the Studio service, so the OS-side scan filter never reported it. Fixed by adding the already-connected source; awaiting re-verification. See [the real radio's verdict](#manual-hardware-verification-the-real-radios-verdict-criterion-1-fails-5-open).
- [x] The handshake completes — device info, lock state, Capability Probes — and routes enable per probe results *(proven by tests; not yet observed on the real radio, because nothing was ever listed)*
- [x] Writes stay within ATT_MTU−3; responses via indications are confirmed before the next is expected *(proven by tests; not yet observed on the real radio)*
- [x] A link drop surfaces as a visible error with reconnect offered; the app never hangs *(proven by tests; not yet observed on the real radio)*
- [ ] Manual verification against a real Temper (or any Studio-enabled ZMK board) is recorded in the ticket — **open**: the run against the real Temper failed on discovery (below), and the fix has not yet been re-verified on hardware.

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

**Discovery has two sources, because one of them cannot see a connected
keyboard** (see [the real radio's verdict](#manual-hardware-verification-the-real-radios-verdict-criterion-1-fails-5-open)):

- `startScanning()` → `scanForPeripherals(withServices: [studio])`. This finds a
  keyboard that is **not** connected to the Mac, which advertises the Studio
  service normally.
- `retrieveConnected()` → `retrieveConnectedPeripherals(withServices: [studio])`.
  This finds a keyboard that **is** connected to the Mac: while it is, its
  advertisement carries battery (180F) and HID (1812) and nothing else, so the OS
  scan filter drops it before any of our code runs. The OS returns exactly the
  connected peripherals exposing the Studio service — the same filter, applied by
  the system instead of by the packet.

Both answers are reported as the same `.discovered` event and folded by the same
`BLEKeyboardList.ingest`, keyed on `CBPeripheral.identifier`, so a keyboard seen by
both is **one row** (`BLEKeyboard.merged(with:)`: a real name beats the fallback, a
newer real name beats an older one, and a measured RSSI is never replaced by "not
measured"). The retrieved set is queried **when a scan starts, when the radio
reports ready** (its first answer cannot be truthful before then), and **every two
seconds while scanning** — `retrieveConnectedPeripherals` is a snapshot, not a
stream, so a keyboard woken after Scan was pressed only appears because of that
poll.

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

**Unit tests — `./scripts/check.sh`, 286 tests, 0 failures** (196 before this
ticket; the new ones are in `BLEChunkingTests` 13, `BLEIndicationSequencerTests` 6,
`BLEScanFilterTests` 20, `BLELinkFailureTests` 15, `BLEKeyboardDiscoveryTests` 21,
`BLESessionConnectTests` 15; 431 unit tests once the integration tip's tickets 09,
10 and 16 are merged, still 0 failures):

| Criterion | Proven by |
| --- | --- |
| 1. Listed by name, and connects | **advertised source:** `BLEKeyboardDiscoveryTests.testAScanListsOnlyStudioKeyboardsByTheirAdvertisedName`, `BLEScanFilterTests` (name, non-Studio ignored, unconnectable ignored, dedupe, ordering), `BLESessionConnectTests.testChoosingAKeyboardByNameConnectsIt`; **already-connected source:** `BLEKeyboardDiscoveryTests.testAKeyboardAlreadyConnectedToThisMacIsListedByName`, `testAKeyboardFoundByBothSourcesIsOneRow`, `testARetrievedPeripheralWithNoNameUsesTheScanFallback`, `testAnAlreadyConnectedPeripheralWithAnotherServiceIsNotListed`, `testTheRetrievedSetIsQueriedWhenAScanStartsAndWhenTheRadioComesBack`, `testTheRetrievedSetIsRequeriedWhileScanningSoAKeyboardWokenLaterAppears`, `testAStoppedScanStopsRequeryingTheRetrievedSet`, `BLEScanFilterTests.testAKeyboardSeenByBothSourcesIsStillOneRow` and friends, `BLESessionConnectTests.testAKeyboardFoundThroughTheConnectedSetConnectsAndRunsTheHandshake`; **scan-state truth:** `testARadioThatComesBackResumesTheScanThatWasAskedFor`, `testARadioThatComesBackDoesNotStartAScanThatWasStopped` |
| 2. Handshake and routes per probe | `BLESessionConnectTests.testTheHandshakeReportsDeviceInfoLockStateAndProbedCapabilities`, `testAKeyboardWithoutTheForkClosesTheForkOnlyRoutes`, `testALockedKeyboardStillConnectsAndDefersItsForkProbes`, `testAfterTheUnlockTheDeferredProbesSettleAndTheRoutesOpen`, `testSettlingDeferredProbesIsIdempotent` |
| 3. ATT_MTU−3 writes; indications confirmed in order | `BLEChunkingTests` (all 13: several MTUs, larger-than-MTU, exact multiple, empty, zero limit, real encoded Frame), `BLEIndicationSequencerTests` (all 6) |
| 4. Drop is visible, reconnect offered, no hang | `BLESessionConnectTests.testADroppedLinkIsAVisibleFailureWithReconnectOffered`, `testTheAppNeverReconnectsOnItsOwn`, `testReconnectingAfterADropRunsTheWholeHandshakeAgain`, `testAConnectRefusalExplainsItselfAndStillOffersTheKeyboard`, `testAFailedHandshakeEndsTheSessionVisiblyAndOffersReconnect` |

**UI tests — `./scripts/ui-test.sh`, 7 tests, 0 failures** (17 after the merge,
with the canvas, quick-assign and behaviours suites), including the updated
ticket-08 first-launch test: the BLE section says "Not scanning", offers an enabled
**Scan**, says the scan is filtered on the ZMK Studio service, and says no keyboard
has been listed yet — rather than the old "Not available yet" placeholder.

**In the running app (Xcode Debug build).** The connect screen renders the BLE
section as intended: status "Not scanning", the scan/pairing copy, and "No keyboards
listed yet. Press Scan; the keyboard must be switched on and paired with this Mac."
Pressing **Scan** moves the status to "Scanning…", the empty copy to "Looking for a
keyboard that speaks ZMK Studio…", and the button to **Stop**, with no hang and no
crash — the radio was available and authorised. (An earlier note here said this
proved "no hardware in range". That was wrong: the keyboard *was* there and awake,
and the real reason it was not listed is the diagnosis below.)

## Manual hardware verification: the real radio's verdict (criterion 1 fails, 5 open)

**A hardware-verification run against the owner's real Temper** (`RanTemper`,
`C2:B2:53:7D:15:E2`, vendor `0x1D50`, connected to this Mac) found that **criterion 1
fails on a real radio**: the keyboard never appeared in the connect screen. Criteria
2–4 were never reached on hardware (they remain proven by unit tests only), and
criterion 5 is open. Criterion 1 and 5 are left unticked above.

### Why: a connected ZMK keyboard does not advertise the Studio service

Three independent proofs, all on this Mac:

1. **The app's scan.** 242 s of `Scanning…` across two clean windows with three
   re-scans each → no rows, no `issue` state. Radio powered and authorised, no TCC
   prompt, no hang. The failure was discovery, not the link.
2. **A throwaway CoreBluetooth central** (an ad-hoc-signed probe app run outside
   this repo), immediately before and after, while `system_profiler` still showed
   RanTemper `Connected`:

   ```
   ADVERT name=RanTemper services=[180F,1812] overflow=[] solicited=[]
   ```

   The advertisement carries **battery (180F) + HID (1812) only**. The Studio
   service UUID `00000000-0196-6107-C967-C5CFB1C2482A` is **not in the advertising
   packet**, even though the GATT server serves it. `scanForPeripherals(withServices:)`
   matches *advertised* services, so the OS filtered the keyboard out before
   `BLEScanFilter` ever saw an advertisement.
3. **The same probe, retrieving instead of scanning.**
   `retrieveConnectedPeripherals(withServices: [studio])` →
   `DID_CONNECT`, `SERVICES [00000000-0196-6107-C967-C5CFB1C2482A]`,
   `CHARACTERISTIC 00000001-… properties=42 write=true indicate=true` — exactly the
   GATT this driver needs. It cancelled the link straight afterwards; HID typing was
   unaffected.

Radio PASS, keyboard PASS, pairing/encryption PASS, Studio GATT PASS, **discovery
FAIL**. (An earlier retrieve attempt returned 0 only because the keyboard was asleep
at that moment; it returns the keyboard when the keyboard is awake and reachable.)

### What changed in response

The already-connected query is now a second source of rows, behind the same seam
(`BLEDriving.retrieveConnected()`), so it is unit-tested without a radio:

- merged into the same list, deduplicated by `CBPeripheral.identifier`, so a keyboard
  seen by both sources is one row;
- the row carries `CBPeripheral.name`, falling back to the same
  `"Unnamed Studio keyboard"` text the scan path uses when there is no name;
- still Studio-only: the retrieve query is service-filtered by the OS, and a
  retrieved candidate that somehow exposed another service is rejected by
  `BLEScanFilter` like any advertisement — no unfiltered scan anywhere;
- queried on scan start, on radio recovery, and every two seconds while scanning, so
  a keyboard woken after Scan was pressed still appears.

### What a human still has to confirm

The script below is unchanged and is still the right one now that discovery has a
source for a connected keyboard:

1. Wake the Temper and make sure it is not connected to another host; pair it with
   the Mac once (System Settings › Bluetooth) — the Studio characteristic requires
   an encrypted link, so an unpaired attempt is refused with the pairing sentence.
2. Build and launch: `./scripts/check.sh`, then open the app.
3. Press **Scan** in the Bluetooth LE section. The keyboard must appear **by name**
   within a few seconds — now including the case where it is already connected to
   the Mac (that is the case the first run missed). A nearby non-Studio keyboard (or
   a mouse) must not appear — that is the filter.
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
   did), and tick criteria 1 and 5 only if they really pass.
