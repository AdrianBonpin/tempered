# 11: Plain-English behaviour tooltips

**What to build:** Choosing does not require knowing ZMK syntax: behaviours and parameters explain themselves in plain English derived from the firmware's own metadata — "Hold = Layer 1, Tap = Space" — with HID usage parameters rendered by human name.

**Type:** feature

**Blocked by:** 10

**Seams:** Device model (seam 4): the phrase derivation is pure logic tested against metadata fixtures. Catches derivation correctness across the metadata's behaviour families. Misses visual tooltip timing, verified by eye.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/18
**Tracker state:** in_progress
**Status:** in_progress

- [ ] A layer-tap style binding's tooltip reads as hold/tap plain English built from its parameters
- [ ] HID usage parameters render human names (e.g. "Space"), never raw codes alone
- [ ] Derivation covers every behaviour family the metadata exposes, including custom behaviours by display name
- [ ] Phrases are unit-tested against metadata fixtures with independently written expected strings
