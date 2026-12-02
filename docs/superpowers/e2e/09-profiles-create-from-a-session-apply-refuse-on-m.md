# Flow 9 - profiles: create from a session, apply, refuse on mismatch

**Test:** `Tests/TemperedUITests/ProfilesUITests.swift` -> `testProfilesCreateApplyAndRefuseOnMismatch`
**Result:** passed in 17.007 s
**Run:** `./scripts/ui-test.sh` on `59a73ee` - 33 UI tests, 0 failures, 269.8 s
**Gate:** `scripts/lint.sh` stage 3 resolves every entry in the flow map and refuses two
entries claiming the same number.

## What this proves

This flow drives the real app through XCUITest (in Demo Mode, or from launch for flow 1).
It is evidence that the surface is reachable, operable and observable from outside the
process. It is not evidence that the implementation is correct - the unit suite and the
named seam tests carry that.

Environment and the full map are in `README.md` beside this file.
