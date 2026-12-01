# 17: BLE connect end-to-end through the shell

**What to build:** A real keyboard connects over the air: the connect screen lists BLE keyboards by name with the scan filtered on the Studio service, picking one negotiates the encrypted link, writes respect the negotiated MTU, indications are confirmed one at a time, the handshake and Capability Probes run — and a dropped link surfaces with reconnect offered.

**Type:** feature

**Blocked by:** 05, 08

**Seams:** Scripted handshake tests ride seam 2; real CoreBluetooth is that seam's stated miss — verified manually against real hardware.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/15
**Tracker state:** in_progress
**Status:** done

- [x] A scanning ZMK keyboard appears by name in the connect screen and connects *(observed on the real radio, round 2: `RanTemper` was listed 5.4 s after Scan, row label exactly `RanTemper`, id `3CB06B51-…`; Connect reached the shell in 1.6 s with device name `RanTemper` and no demo banner. Round 1 failed this criterion — see [the round-1 diagnosis](#round-1-the-diagnosis-the-fix-exists-for))*
- [x] The handshake completes — device info, lock state, Capability Probes — and routes enable per probe results *(observed on the real radio, round 2, in both lock states on one keyboard: unlocked → Combos and Behaviours enabled, no "Not confirmed" badge; locked → both "Not confirmed" and disabled, with the unlock modal shown. The mid-session unlock that would settle the deferral is a separate, still-open defect — see [follow-ups](#follow-ups-found-on-hardware-out-of-scope-for-this-ticket))*
- [x] Writes stay within ATT_MTU−3; responses via indications are confirmed before the next is expected *(observed on the real radio, round 2 for the round-trip: a `set_layer_binding` landed — `Key 0, unknown behaviour 4` → `Key 0, 0x70014, KP, Key Press` — across hundreds of indication-borne replies with no `unconfirmedArrival`. Honest caveat: the ATT chunk **byte sizes** were not measured on the radio, so the `ATT_MTU−3` arithmetic itself remains unit-proven rather than radio-measured)*
- [x] A link drop surfaces as a visible error with reconnect offered; the app never hangs *(observed on the real radio, round 2: the keyboard was switched off ~02:12:05; the app noticed in ~2 s with the visible "The link to RanTemper was lost. Reconnect to keep editing — Tempered will not reconnect on its own…", an enabled Reconnect button, no shell after 30 s without a click, and one click reconnected in one attempt)*
- [x] Manual verification against a real Temper (or any Studio-enabled ZMK board) is recorded in the ticket — round 2 ran the whole script on the owner's Temper: connected, drove the shell, wrote to it, dropped it, reconnected it, and left its keymap intact.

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
keyboard** (see [round 1's diagnosis](#round-1-the-diagnosis-the-fix-exists-for)):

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

**The deferred-probe gap is wired; closing it on real hardware is still open.**
A locked keyboard answers `UNLOCK_REQUIRED` to both Capability Probes (they are
secured handlers), so `StudioClient` records them as `.unprobed` and lists them in
`ProbedCapabilities.deferredUntilUnlock`.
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

Round 2 then found that on a real keyboard the announcement this depends on never
arrives mid-session: nothing re-reads `get_lock_state`, so `applyLockState` is never
called and the deferred probes never settle without a reconnect. That defect is
recorded as [follow-up 1](#follow-ups-found-on-hardware-out-of-scope-for-this-ticket)
and is out of scope here — the wiring this ticket added is the half that is testable
without hardware, and it is what a follow-up will drive.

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
`BLESessionConnectTests` 15):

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

**On the integration branch, after this ticket was merged with `--no-ff`** (Xcode
27.2, Swift 6.4.2, xcodegen 2.49.0):

- `./scripts/check.sh` → layout staleness → icon slots → lint → generate → build →
  unit tests, `** TEST SUCCEEDED **`, **431 unit tests, 0 failures** (341 before
  this ticket, plus its 90), `==> check passed`.
- `./scripts/ui-test.sh` → `** TEST SUCCEEDED **`, **17 UI tests, 0 failures**.
- `APPLE_SIGNING_IDENTITY="Developer ID Application: …" ./scripts/release.sh
  --arch arm64 --skip-notarize` → `verify-release: PASS — 2 artifact(s) Developer
  ID signed (arm64)`, `entitlements: none (minimal verified set: empty)` — the
  release assertions still hold with the BLE transport compiled in.

**In the running app (Xcode Debug build).** The connect screen renders the BLE
section as intended: status "Not scanning", the scan/pairing copy, and "No keyboards
listed yet. Press Scan; the keyboard must be switched on and paired with this Mac."
Pressing **Scan** moves the status to "Scanning…", the empty copy to "Looking for a
keyboard that speaks ZMK Studio…", and the button to **Stop**, with no hang and no
crash — the radio was available and authorised. (An earlier note here said this
proved "no hardware in range". That was wrong: the keyboard *was* there and awake,
and the real reason it was not listed is the diagnosis below.)

## Manual hardware verification: the real radio's verdict (round 2: PASS)

**Round 2, against the owner's real Temper** (`RanTemper`, `C2:B2:53:7D:15:E2`,
vendor `0x1D50`, connected to this Mac, firmware with Studio enabled), after the
already-connected discovery source landed: **all five criteria pass.** The run
covered both lock states on the same keyboard, wrote to the device over the radio,
powered the keyboard off mid-session, and reconnected by hand.

| Criterion | Verdict on the real radio | What was seen |
| --- | --- | --- |
| 1. Listed by name, and connects | **PASS** | the row appeared **5.4 s** after Scan, label exactly `RanTemper`, id `3CB06B51-…`; Connect reached the shell in **1.6 s**, with device name `RanTemper` and `demoBanner=false` |
| 2. Handshake and routes per probe | **PASS** | both lock states on one keyboard: unlocked → Combos and Behaviours enabled, no "Not confirmed" badge; locked → "Not confirmed", both disabled, unlock modal shown |
| 3. ATT_MTU−3 writes; indications confirmed in order | **PASS for the round-trip** | `set_layer_binding` landed over the radio (`Key 0, unknown behaviour 4` → `Key 0, 0x70014, KP, Key Press`); hundreds of indication-borne replies, no `unconfirmedArrival`. **Caveat:** the chunk byte sizes were not measured, so the arithmetic remains unit-proven |
| 4. Drop visible, reconnect offered, no hang, no self-reconnect | **PASS** | owner powered the keyboard off ~02:12:05; the app noticed in ~2 s with the visible "The link to RanTemper was lost. Reconnect to keep editing — Tempered will not reconnect on its own…"; enabled Reconnect button; no shell after 30 s without a click; **one** click reconnected in one attempt |
| 5. Manual verification recorded | **PASS** | connected, drove the shell, wrote to it, dropped it, reconnected it — this record |

Also verified in the same round:

- The keyboard restored its keymap from NVS after a power cycle (key 0 read
  "unknown behaviour 4" again before that run's switch-off).
- **No `save_changes` was ever sent** during the write test, so nothing the agent did
  reached NVS. **The owner's keymap is intact.**

Round 1 failed criterion 1 on this same keyboard, and that diagnosis is why the fix
exists — it is kept below, because it is the part a future reader needs.

### Round 1: the diagnosis the fix exists for

**A hardware-verification run against the owner's real Temper** (`RanTemper`,
`C2:B2:53:7D:15:E2`, vendor `0x1D50`, connected to this Mac) found that **criterion 1
fails on a real radio**: the keyboard never appeared in the connect screen. Criteria
2–4 were never reached on hardware, and criterion 5 was open. Round 2 (above) is
the re-verification that passed after the fix below landed.

#### Why: a connected ZMK keyboard does not advertise the Studio service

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

#### What changed in response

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

#### Round 1's hand-off script, discharged in round 2

The round-1 script asked for: wake the keyboard and pair it once; build and launch;
press **Scan** and see it listed **by name** within a few seconds — including the
already-connected case the first run missed, and no non-Studio device; press
**Connect** and reach the shell with the sidebar name, a lock indicator and
Combos/Behaviours on a Temper; if locked, press `&studio_unlock` and expect the
deferred probes to settle without reconnecting; switch the keyboard off mid-session
and expect the lost-link sentence and a **Reconnect** button, with no hang and no
self-reconnect.

Round 2 executed it. Every step behaved except the mid-session unlock, which did not
settle — see [follow-up 1](#follow-ups-found-on-hardware-out-of-scope-for-this-ticket).

## Follow-ups found on hardware (out of scope for this ticket)

1. **A live session never notices an unlock.** `EditorSession.applyLockState` only
   runs off `client.lockStateUpdates()`, and nothing re-reads `get_lock_state`
   mid-session; the only re-read in the app is `runSyntheticUnlock`'s, which is
   Demo Mode only. Consequence on a real keyboard: pressing `&studio_unlock` while
   a session is live changes nothing — the non-dismissable locked modal sticks, and
   the deferred Capability Probes never settle, so Combos and Behaviours stay
   "Not confirmed" until the user reconnects. A **fresh handshake does report
   Unlocked**, so the state is right at connect time; this is a mid-session gap, not
   a handshake bug. The fix belongs in a follow-up that either polls
   `get_lock_state` or reacts to the firmware's announcement reaching
   `StudioClient`.
2. **Every keycap label renders a hex usage on this firmware.** On the real keyboard
   the key canvas shows labels like `Key 1, 0x7001A, KP, Key Press`, where Demo Mode
   shows a key name (`Q`) for the same binding, because ZMK sends `0x70000 | usage`
   for keyboard-page HID codes while `HIDUsageName.short` looks up bare usages (its
   table has `0x1A` → `W`, and nothing for `0x7001A`), so every key falls through to
   the hex fallback. Cosmetic, but it is the difference between a keymap a person
   can read and one they cannot.
3. **A spurious refusal after a successful assign.** The behaviour picker showed
   "The keyboard refused these parameters." after an assign that had in fact landed
   (the key did change). A false failure message on a successful write is worse than
   no message, and needs its own diagnosis.
