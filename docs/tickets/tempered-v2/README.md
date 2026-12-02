# Tempered v2

**Spec:** docs/superpowers/specs/2026-12-02-tempered-v2.md
**Baseline:** a76d73cca9cabbb18b288362de53f98c8c5ccaef
**Branch:** feat/tempered-v2
**Spec issue:** https://github.com/AdrianBonpin/tempered/issues/31

## Graph

| Ticket | Blocked by | Delivers |
| --- | --- | --- |
| 01 | None | Keycode catalogue: every ZMK keycode named, honest unknown-usage copy |
| 02 | None | Editor shell pass: Session-first sidebar, "Editor" rename, no lock icon, collapsible rail |
| 03 | None | Home screen: Your Keyboard first, compact Demo card |
| 04 | None | Reset to Stock Settings reports the truth (timeout + read-back + race fix) |
| 05 | None | Temper firmware battery config flip (in temper-case-and-config) |
| 06 | 02 | Disconnect from the editor |
| 07 | None | Canvas legibility: keycap spacing, layer-key markers, "held open by" |
| 08 | 01 | Settings pane: modifier display (macOS / Windows / Text) |
| 09 | 01 | Key Selector: grouped, searchable list modal |
| 10 | 09 | Key Selector: full keyboard view |
| 11 | 02 | Profiles: store, create, survive relaunch |
| 12 | 11 | Profiles: inline management popover |
| 13 | 11 | Profiles: apply with validation and graceful refusal |
| 14 | 11 | Profiles: file import and export |
| 15 | 02 | Battery in the Session section during a BLE session |
| 16 | 02, 07 | Keyboard Test over USB |
| 17 | 16 | Keyboard Test over BLE |
| 18 | 01–17 | v2 docs pass: README + AGENTS |

Initial frontier (history — the tickets that were startable on day one): **01, 02, 03, 04, 05, 07**.

Decisions recorded alongside this run: [ADR 0003](../../adr/0003-profiles-stored-app-side.md)
(Profiles are app-stored data, never the keyboard's live state) and
[ADR 0004](../../adr/0004-non-rpc-device-surfaces.md) (battery and the Keyboard Test
read platform channels, under the honest-degradation rules).
**Spec state:** done
