# 18: Temper profile recognition at connect

**What to build:** A Temper feels configured on first connect: recognized by its reported device name, the Temper profile supplies the bundled Physical Layout and the Behaviour Picker's defaults — verified against real hardware, with the same profile path exercised in Demo Mode.

**Type:** feature

**Blocked by:** 06, 10, 17

**Seams:** Device model (seam 4) for recognition and profile application; manual hardware verification for the real-device path.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/22
**Tracker state:** in_progress
**Status:** done

- [x] Connecting a Temper applies the profile: the bundled layout is the drawn layout and the picker's defaults are in place
- [x] Recognition keys off the reported device name; a non-Temper board gets no Temper profile
- [x] The Demo Mode Temper persona exercises the same profile path in tests
- [x] Manual verification against a real Temper is recorded in the ticket — performed against the owner's `RanTemper` (below), with the two halves stated there marked **not observed**

## What was built

| Piece | Where | What it decides |
| --- | --- | --- |
| `DeviceProfile` | `Sources/Tempered/Device/DeviceProfile.swift` | Recognition (name → profile, or nothing) and the two things a profile supplies |
| `PickerDefaults` | same file | The Behaviour Picker's pre-fill for a recognised keyboard |
| `PhysicalLayoutChoice` + `PhysicalLayoutShape` | `Sources/Tempered/Keymap/PhysicalLayoutChoice.swift` | Which Physical Layout is drawn, and who chose it |
| `BehaviourParameterEditor.preferredParameter(from:layerIDs:usageEncoding:)` | `Sources/Tempered/Picker/BehaviourParameterEditor.swift` | A profile default, used only where the metadata's own bounds admit it |
| `EditorSession.deviceProfile` | `Sources/Tempered/Shell/EditorSession.swift` | Applied in `begin` from the name `core.get_device_info` reported; cleared in `tearDownLink()` |
| `KeymapLoader.loadKeymap(using:profile:)`, `KeymapModel.load(using:profile:)` | `Sources/Tempered/Keymap/` | The drawn layout and the picker's drafts, from one decision made at connect |
| `SyntheticDevicePersona.reportedName`, `.otherKeyboard` | `Sources/Tempered/Device/SyntheticDevice/` | The fixture can now report someone else's name — the negative case |

Recognition is a pure, Foundation-only function: `DeviceProfile.applied(toReportedName:)`. The whole
rule is documented on it; in one line, an **exact, case-sensitive match on the reported name**, with
surrounding whitespace trimmed and nothing else normalised (`RanTemper` matches; `rantemper`,
`RanTemper-1`, `Ran Temper`, `Temper`, `Lucky65` do not). `TemperProfile.deviceName` reads the same
`DeviceProfile.KeyboardModel.temper.reportedName`, so the fixture and the rule cannot drift.

## Which source wins when the two disagree

A profile is additive and never authoritative (`PhysicalLayoutChoice` and `DeviceProfile` say so in
full, next to the code):

- **The keyboard's own answer wins whenever it gives one.** A valid `active_layout_index` is never
  overruled, and a layout Tempered does not recognise is drawn as reported. The keyboard is the only
  authority on its own geometry; drawing the bundled keys over a board with different ones would
  misdraw the keyboard the user is looking at.
- **Where the keyboard reports the very layout Tempered bundles, the bundled copy is used** — it is
  the same layout on screen, and the drawn geometry then comes from the generated, staleness-checked
  `TemperLayout` rather than from bytes that merely arrived on a link.
- **Where the keyboard reports no layout at all, a recognised keyboard's profile is the fallback**
  (it knows the geometry exactly); an unrecognised keyboard still gets nothing to draw.
- **Picker defaults are a preference, not an override:** a profile's layer id is used only if the
  keyboard reported that layer, and its usage only if the parameter's domain admits the keyboard
  page. Anything else falls back to the metadata's own answer, so a profile can never put a value on
  the wire that the keyboard would refuse.

## Proof (automated)

`./scripts/check.sh` → exit 0: layout staleness, icon slots, lint, generate, build, **663 unit tests,
0 failures** (645 before this ticket on the integration branch; `DeviceProfileTests` adds 18).
`./scripts/ui-test.sh` → exit 0: **17 UI tests, 0 failures** (113.2 s in-test, 118.7 s wall).

| Criterion | Test |
| --- | --- |
| Reported name recognises | `DeviceProfileTests.testTheNameATemperReportsIsRecognised` |
| Near misses rejected | `DeviceProfileTests.testNearMissesAreNotTheTemper`, `…testSurroundingWhitespaceIsIgnoredButNothingInsideTheNameIs` |
| Stock keyboard gets nothing | `DeviceProfileTests.testAStockKeyboardGetsNoProfile` |
| Bundled layout is the drawn layout | `DeviceProfileTests.testTheBundledLayoutIsTheChoiceWhenTheKeyboardReportsIt`, `…testTheBundledLayoutIsTheGeneratedTemperLayout`, and end to end in `…testADemoTemperSessionDrawsTheBundledLayout` (`layoutChoice == .bundled(reportedIndex: 0)`, geometry equal key for key) |
| Keyboard wins on disagreement | `DeviceProfileTests.testTheKeyboardsOwnLayoutWinsWhereItDiffersFromTheBundledOne`, `…testAnOutOfRangeActiveIndexPrefersTheBundledCopyTheKeyboardOffers`, `…testAKeyboardThatReportsNoLayoutDrawsTheBundledOneOnlyWhenItHasAProfile` |
| Picker defaults from the profile | `DeviceProfileTests.testPickerDefaultsComeFromTheProfileForATemper`, `…testAProfileUsageDefaultIsWrittenInTheDevicesOwnSpelling`, `…testAProfileDefaultTheKeyboardCannotAcceptIsNotUsed`, `…testAProfileHasNoOpinionOnABehavioursOwnShape` |
| Demo Mode takes the same path | `DeviceProfileTests.testADemoTemperSessionAppliesTheProfileAndLeavingDropsIt`, `…testALockedTemperSessionAppliesTheSameProfile`, `…testADemoTemperSessionDrawsTheBundledLayout` — `startDemo` reaches `begin`, which recognises what `core.get_device_info` answered; there is no demo-only branch |
| Non-Temper through a real `StudioClient` | `DeviceProfileTests.testASessionAgainstAnotherKeyboardAddsNothing` (persona `.otherKeyboard`, name `Lucky65`, `layoutChoice == .reported(index: 0)`, `deviceProfile == nil`) |
| Apply/leave is idempotent and reverses | `…testADemoTemperSessionAppliesTheProfileAndLeavingDropsIt`, `…testALockedTemperSessionAppliesTheSameProfile` |

Note on the negative case: every Synthetic Device persona before this ticket was the **Temper's
board**, `.stockUpstream` included (the same hardware on stock ZMK firmware) — so it reports
`RanTemper` and *does* recognise, deliberately: the profile is a fact about the keyboard, not about
its firmware (`DeviceProfileTests.testTheTemperRunningStockFirmwareIsStillATemper`). The "no profile"
case therefore needed a device with someone else's name, which is the new `.otherKeyboard` persona
(`reportedName: "Lucky65"`); `.stockUpstream`'s reported name was left alone.

## Manual verification against a real Temper — performed, with two halves not observed

The steps below were run on the owner's `RanTemper`. What was **observed**:

1. **Preconditions measured first:** no `/dev/cu.usbmodem*` node existed, `RanTemper` sat under Bluetooth as
   *Not Connected*, and the connect screen agreed — “No ports”, “No keyboards listed yet”.
2. **USB discovery without a Refresh:** with the keyboard attached, the USB section listed
   `connect.transport.usb.port.usbmodem101` with the value `RanTemper` — the section re-lists the IORegistry
   every 2 s, so no Refresh was pressed — and connecting reached the editor shell. BLE's
   `retrieveConnected()` likewise listed it once macOS had it as a HID keyboard.
3. **Shell:** `device-name=RanTemper`, `device-kind=Connected keyboard`, `demo.banner=false`. The name the
   session recognised is therefore `RanTemper`, the string recognition keys on.
4. **A locked keyboard is honest about it:** run 1 arrived **locked** — `lock.state=Locked`,
   `keymap.failed=The device refused a request because it is locked…`, `keycaps=0`, lock modal up. Nothing
   was unlocked from the client; the owner pressed the physical `&studio_unlock` key.
5. **Run 2, unlocked:** 36 keycaps (`keymap.key.0…35`), footer `Default Layout · 36 keys · KEY · 36 bindings`,
   and the four rotated thumb keys fanned exactly where `TemperLayout` puts them (r = -1500 on keys 31–34).
   Layer strip `KEY, CTL, NAV, NUM, FUN, FPS, FRG` with KEY active and “4 free”; all three routes open, no
   error state. So the Temper board **is** the drawn board.

Two halves are **NOT OBSERVED**, and are recorded as such rather than inferred:

- **Whether the drawn layout is the bundled copy or the keyboard's report.** Both carry the name
  “Default Layout”, so the UI cannot distinguish them; what the hardware verified is the observable
  consequence — the Temper board is drawn. Which source won is proven in `DeviceProfileTests`
  (`layoutChoice == .bundled(reportedIndex: 0)`), not on hardware.
- **The profile's picker defaults.** Opening the picker on an existing binding shows that key's **current**
  binding (`picker.current=W`), because `BehaviourDraft` keeps an existing behaviour's parameters verbatim;
  the profile defaults only appear on a behaviour the key does not already carry, and selecting one writes to
  the keyboard immediately. That would have mutated the owner's live keymap, so it was not done. The defaults
  are proven in `DeviceProfileTests` and in Demo Mode instead.

Reproduction steps, for the record:

1. `./scripts/build.sh` — it prints the DerivedData path; launch
   `$DERIVED_DATA/Build/Products/Debug/Tempered.app`.
2. Connect the real Temper over BLE (or USB: pick the CDC-ACM port), and unlock it with the
   `studio_unlock` key if the lock modal appears.
3. Confirm the reported name the session recognises is `RanTemper` — it is shown in the shell header,
   and it is what recognition keys on. A different name means no profile: that is a finding, not a bug
   to paper over; record the exact string.
4. Choose the Keymap route and confirm the canvas draws the Temper's 36-key board with the four
   rotated thumb keys fanned — i.e. the same picture Demo Mode's Temper persona draws.
5. Select a key and open the Behaviour Picker; choose a layer behaviour (`Momentary Layer`) on a key
   that does not already carry it and confirm the layer default is `KEY` (the base layer), and that a
   key behaviour's key default is `A`. (This is the half above that was not run: it writes to the
   keyboard.)
6. Leave the session (or quit) and connect a **different** ZMK keyboard if one is available; confirm
   no Temper layout and no Temper defaults follow it.
