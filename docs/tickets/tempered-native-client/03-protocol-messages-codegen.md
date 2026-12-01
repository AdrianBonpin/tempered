# 03: Protocol messages generate and compile

**What to build:** The ZMK Studio protocol exists as committed Swift types: a committed script runs protoc over the pinned fork protos (the same revision the firmware builds) with the documented include root, commits the generated message files, and regenerating on a clean tree is byte-stable. The request/response/notification envelope across all five subsystems compiles into the app.

**Type:** chore

**Blocked by:** 01

**Seams:** Preparatory for seams 1–2: regeneration stability catches pin drift and toolchain mismatch; misses all behavior.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/5
**Tracker state:** in_progress
**Status:** done

- [x] The codegen script uses the pinned protocol source revision and documents the pin
- [x] Generated Swift types cover core, behaviors, keymap, and the fork's combos and custom-behaviour extensions
- [x] Regeneration is byte-stable: running the script on a clean tree changes nothing
- [x] The envelope's request/response/notification oneofs compile and are constructible in tests
