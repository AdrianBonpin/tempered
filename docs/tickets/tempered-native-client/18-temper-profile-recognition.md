# 18: Temper profile recognition at connect

**What to build:** A Temper feels configured on first connect: recognized by its reported device name, the Temper profile supplies the bundled Physical Layout and the Behaviour Picker's defaults — verified against real hardware, with the same profile path exercised in Demo Mode.

**Type:** feature

**Blocked by:** 06, 10, 17

**Seams:** Device model (seam 4) for recognition and profile application; manual hardware verification for the real-device path.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/22
**Tracker state:** in_progress
**Status:** in_progress

- [ ] Connecting a Temper applies the profile: the bundled layout is the drawn layout and the picker's defaults are in place
- [ ] Recognition keys off the reported device name; a non-Temper board gets no Temper profile
- [ ] The Demo Mode Temper persona exercises the same profile path in tests
- [ ] Manual verification against a real Temper is recorded in the ticket
