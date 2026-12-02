# 21: Right rail complete

**What to build:** The right rail keeps its Keychron promises: a Physical Layout selector, Export / Import / Reset wired to the keymap document, and Reset meaning exactly one thing — Restore Stock Settings — behind a strong confirmation that mentions Export first, with Discard Unsaved Changes remaining a separate, always-visible control.

**Type:** feature

**Blocked by:** 13, 20

**Seams:** Keymap document (seam 5) + Synthetic Device (seam 3) for reset semantics. Catches wiring and the destructive-verb guards. Misses hardware reset behavior — check against a real keyboard when available.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/24
**Tracker state:** in_progress
**Status:** in_review

- [x] The Physical Layout selector lists the device's layouts and switches the active layout through the device's own operation
      — `DocumentRailModel.readLayouts` / `selectLayout` call `keymap.get_physical_layouts` and
      `keymap.set_active_physical_layout`; `DocumentRailTests.testSwitchingALayoutGoesThroughTheKeyboardsOwnOperation`
      proves the switch is the keyboard's write (a scripted two-layout keyboard records the index it was sent), and
      `testTheKeyboardsOwnLayoutRefusalIsReportedAndChangesNothing` pins the device's own
      `INVALID_LAYOUT_INDEX` refusal. A single reported layout — a Temper — is stated, not offered as a choice
      (`RightRailUITests`).
- [x] Export and Import open native save/open dialogs wired to the keymap document
      — `KeymapArchiveFile.swift`: `ArchiveFilePanels` (`NSSavePanel` / `NSOpenPanel`, shown with `begin`, so no
      modal run loop) behind `KeymapArchiveFileIO`; the flow is `KeymapArchiveTransfer.export` / `prepare` / `apply`
      and the document's own `fileExtension`, with `RanTemper-keymap.json` derived from the device name.
      `DocumentRailTests.testExportWritesTheDocumentTheKeyboardReported`, `testARefusedImportNamesEveryItemAndWritesNothing`.
- [x] Reset confirms strongly, mentions Export first, and restores Stock Settings
      — `StockSettingsReset`: title "Restore Stock Settings?", a destructive button that names the verb, and a sheet
      whose message begins "Export first …" and whose first button *is* the Export. `core.resetSettings` via
      `StudioClient.restoreStockSettings`; `DocumentRailTests.testTheResetConfirmationOffersExportBeforeItRestoresStockSettings`,
      and the sheet is driven in `RightRailUITests`.
- [x] Discard Unsaved Changes remains a separate control, distinct from Reset in wording and effect
      — the bar above every route (`UnsavedChangesBar`) keeps Save and Discard; the rail's Reset is its own control.
      `DocumentRailTests.testResetAndDiscardAreDifferentVerbsInDifferentWords` asserts different titles, different
      button labels, and that Discard's copy neither mentions Export nor Stock Settings; `RightRailUITests` asserts
      both controls are on screen at once, separately identified.
- [x] Reset against the synthetic Temper restores its compiled-in stock state in the session
      — `DocumentRailTests.testRestoringStockSettingsPutsTheSyntheticTemperBackToStock`: a demo session with an edit,
      then a reset, exports bytes identical to a freshly booted session's, and the caller's
      `session.documentStateDidChange()` moves the generation every route reloads on. `testResetWhileLockedIsReportedAndWritesNoFrame`
      pins the lock gate.
