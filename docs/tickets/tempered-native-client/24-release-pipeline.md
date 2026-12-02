# 24: Release pipeline

**What to build:** A download runs without Gatekeeper complaints: two single-arch DMGs (aarch64 and x86_64), Developer-ID signed with hardened runtime and the minimal verified entitlement set, notarized via notarytool, stapled, published as a GitHub Release with notes — and the bundle identifier settled with the owner before the first signed build.

**Type:** infra

**Blocked by:** 01, 02

**Seams:** None of the six — release verification follows the prior-art pattern: assert Authority=Developer ID Application; ad-hoc-looking builds fail.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/6
**Tracker state:** done
**Status:** done

- [x] The bundle identifier and display name are decided with the owner (open question 1) and used consistently
- [x] A release workflow builds both arches, signs with hardened runtime, notarizes, staples, and publishes the DMGs with release notes
- [x] Verification asserts Authority=Developer ID Application on both artifacts; an ad-hoc-looking build fails the pipeline
- [x] Entitlements are the minimal verified set (open question 4) — the WKWebView set is absent unless proven needed
- [x] All seven Apple secrets live only in CI variables; nothing secret is committable

Every executable step of the workflow now runs to a zero exit with stubbed
credentials and a stubbed Apple service ("Workflow steps executed" below);
notarization, stapling and publication have still never happened for real.
See "Not verified here".

## What landed

| File | Role |
| --- | --- |
| `.github/workflows/release.yml` | Separate workflow (CI untouched). Tag push `v*` and manual dispatch; thin wrapper around the scripts below. |
| `scripts/release.sh` | The pipeline itself: per arch, `xcodebuild archive` → Developer ID sign (`--options runtime --timestamp`) → verify → notarize + staple the `.app` → build the DMG → sign the DMG → notarize + staple the DMG → verify. Writes the verified DMG paths to `.build/release/artifacts.txt`. |
| `scripts/verify-release.sh` | The release assertion, usable with no secret on any `.app` or `.dmg` a maintainer downloads. |
| `scripts/require-release-secrets.sh` | Fail-closed credential check; prints secret **names** only. |
| `Signing/Tempered.entitlements` | The minimal verified set: empty, with the reasoning for each absent candidate entitlement in the file. |
| `project.yml` | `CODE_SIGN_ENTITLEMENTS`, `ENABLE_HARDENED_RUNTIME: YES`. Local builds keep resolving their identity through `$(TEMPERED_LOCAL_SIGN_IDENTITY)` (the integration branch's indirection, `-` by default); `release.sh` overrides `CODE_SIGN_IDENTITY` on the `xcodebuild` command line, so no published build can inherit the local-development identity. |

**Identity.** `com.adrianbonpin.tempered` / "Tempered" — the spec's working
default, unchanged, so the two-place invariant in `AppInfo` / `project.yml` and
`AppInfoTests` stay green.

**Entitlements (open question 4).** Verified, not copied: the minimal set is the
empty set. Hardened runtime is a *signature* option, not an entitlement; no App
Sandbox (direct distribution, and the BLE/USB transports and Export/Import paths
are not sandbox-shaped); no JIT, no dyld environment variables, no
`disable-library-validation` (no plugins, no third-party dylibs); no WKWebView
set (there is no WebView — a non-negotiable in the spec and AGENTS.md). The
entitlements file documents each absence, and `verify-release.sh` fails on any
entitlement key it was not explicitly told to expect.

**Secrets.** Every `secrets.*` reference in the workflow is an `env:` mapping;
none is interpolated into a `run:` body, echoed, or written into the repository:
`APPLE_CERTIFICATE`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_SIGNING_IDENTITY`,
`KEYCHAIN_PASSWORD`, `APPLE_API_KEY`, `APPLE_API_ISSUER`, `APPLE_API_KEY_CONTENT`.
Not each one exactly once: `APPLE_SIGNING_IDENTITY` is passed to the three steps
that assert or sign with it, and the notarization trio is read by the fail-closed
check and again by the step that writes the `.p8`.

**Trigger.** There is no version tag yet. Cutting one:

```sh
git checkout prod && git pull
git tag v0.1.0 && git push origin v0.1.0
```

or **Actions → Release → Run workflow** with `tag: v0.1.0`. The workflow refuses
a tag that does not exist and never creates one.

## Verified locally (macOS 26 host, Xcode 27.2, Swift 6.4.2, xcodegen 2.49.0)

Signed with the Developer ID identity that exists on this machine
(`Developer ID Application: Adrian Alfred Bonpin (RYYQYRYY9T)`), into
`.build/release`.

- Both archives build: `Tempered-arm64.xcarchive` (`Mach-O 64-bit executable
  arm64`) and `Tempered-x86_64.xcarchive` (`Mach-O 64-bit executable x86_64`).
- Both DMGs are produced and mount, containing `Tempered.app` and the
  `/Applications` symlink.
- **PASS direction** — `scripts/verify-release.sh` on the signed artifacts:

  ```
  Authority=Developer ID Application: Adrian Alfred Bonpin (RYYQYRYY9T)
  TeamIdentifier=RYYQYRYY9T
  CodeDirectory … flags=0x10000(runtime)
  Timestamp=Dec 1, 2026 at 22:40:54
  entitlements: none (minimal verified set: empty)
  arch:       arm64 (single-arch, as expected)
  ```

  and the same `Authority=` line on `Tempered-0.1.0-arm64.dmg` and on both
  `x86_64` artifacts. Exit 0.
- **FAIL direction, ad-hoc** — a debug build forced ad-hoc with
  `TEMPERED_CODE_SIGN_IDENTITY=none` (the identity resolver added by the
  integration branch), and a DMG ad-hoc signed with `-`:

  ```
  Signature=adhoc
  TeamIdentifier=not set
  (no Authority= line)
  verify-release: FAIL: … carries no Authority= line (ad-hoc, or a signature with no named identity)
  ```

  exit 1 in both cases. An unsigned DMG fails earlier, at
  `codesign --verify` (`code object is not signed at all`).
- **FAIL direction, wrong authority** — a local Debug build signed with an
  `Apple Development` identity. This one matters more than the ad-hoc case,
  because it is a *valid* signature chain that `codesign --verify` accepts and
  that even carries a TeamIdentifier:

  ```
  Authority=Apple Development: adrianbonpin@gmail.com (C46Q2RVG2Z)
  verify-release: FAIL: … is signed by 'Apple Development: adrianbonpin@gmail.com
  (C46Q2RVG2Z)', not by a Developer ID Application identity
  ```

  exit 1. The assertion is on the authority, not on codesign's exit status.
- **Entitlements are sufficient** — the hardened-runtime, empty-entitlement
  arm64 build launches and is still alive after 3 s; the minimal set does not
  block startup.
- **The entitlement allow-list fails closed** — a signed build carrying
  `com.apple.security.get-task-allow` is rejected
  (`carries entitlements outside the minimal verified set`), and accepted only
  when that key is named with `--allow-entitlement`. Adding an entitlement is
  therefore a two-place, reviewed change.
- **Fail-closed** — `release.sh` with no `APPLE_SIGNING_IDENTITY` stops before
  compiling anything, and with an identity but no App Store Connect key stops
  before the first `xcodebuild archive`.
- `./scripts/check.sh` exits 0: layout staleness + lint + generate + build +
  **78 unit tests, 0 failures** (AppInfo 5, FrameCodec 27, ProtocolEnvelope 6,
  TemperLayout 5, and 35 across the seven `StudioClient*` suites). The counts grew
  from the 5 that ticket 24 started with as the integration branch took on
  tickets 03, 04, 05 and 06; the gate also gained the lint stage and the
  local-signing identity resolution after this branch began.
- The whole run above was repeated **after** merging the integration tip, so
  it is the merged tree — protos, frame codec and bundled layout included —
  that produces the artifacts, not the smaller tree ticket 24 began on, and the
  DMGs are 2.0 and 2.1 MB rather than the skeleton's 48 KB.
- **The integration branch's local-signing change does not leak into releases.**
  `project.yml` now sets `CODE_SIGN_IDENTITY: "$(TEMPERED_LOCAL_SIGN_IDENTITY)"`
  so local Debug builds use a real development certificate. `scripts/release.sh`
  overrides `CODE_SIGN_IDENTITY` on the `xcodebuild` command line, and the
  archive comes out `Authority=Developer ID Application …` with
  `flags=0x10000(runtime)` — checked on the `.xcarchive` itself, not only on the
  re-signed artifact that ships.

## Workflow steps executed

`bash -n` cannot see the defect class that mattered here: two commands joined on
one line is still valid shell. So every `run:` block of
`.github/workflows/release.yml` was extracted and executed the way Actions would
— a checkout of the working tree, the step's own `env:` mapping with dummy
secret values, `$GITHUB_ENV` carried between steps, `bash -euo pipefail` — with
stubs standing in **only** for the network, Apple's service and the user's
keychain (`brew`, `gh`, `xcrun notarytool|stapler`, `spctl`, and the mutating
`security` subcommands; `security find-identity` runs for real, so the step's own
identity assertion is genuine). Every step exits 0: `Resolve the release tag`,
`Require the seven…secrets`, `Install xcodegen`, `Toolchain versions`, `Import
the Developer ID certificate`, `Prepare the notarization API key`, `Build, sign,
notarize, staple and verify both DMGs`, `Assert Developer ID authority on both
artifacts`, `Publish the GitHub release`. The two `uses:` steps
(`actions/checkout`, `actions/upload-artifact`) are marketplace actions and were
not executed. `.github/workflows/ci.yml` was run through the same harness and
also exits 0 at every step.

The same run doubles as a swallowed-command detector: the keychain step's stub
log shows `create-keychain`, `set-keychain-settings`, `unlock-keychain`,
`import … cert.p12`, `set-key-partition-list`, `list-keychain -d user -s` and
`find-identity` all actually invoked, and the publish step passes both verified
DMG paths plus the generated notes to `gh release create`.

**Repair found by that audit (review round 1).** The first version of the
keychain step had `security create-keychain …` joined onto the end of the
`base64 --decode … > cert.p12` line. `base64` absorbed the `security` call as an
operand and exited 64 (`base64: invalid option -- p`), so the job would have
died before `xcodebuild archive` — the workflow could never have produced a
release. Split into two lines; the step now completes, and the stub log proves
the swallowed command runs. The audit also re-checked every redirect, heredoc
(`<<'EOF'` usage blocks), herestring (`<<<`), `| while` loop and `set -e` AND-OR
list in the workflow and in the three release scripts; nothing else of that
shape was found.

## Not verified here, and why

- **Every workflow step ran with stubbed credentials, never real ones.** The
  dummy `.p12` was never decoded into a usable certificate and no keychain was
  really created, so "a certificate in a throwaway keychain makes
  `codesign --sign` work" is unproven on this machine. The pipeline was
  exercised as logic, not as an authenticated run.
- **Notarization and stapling against Apple's service.** No App Store Connect
  API key exists on this machine. `xcrun notarytool submit`, `xcrun notarytool
  history`, `xcrun stapler staple` and `spctl` were replaced by stubs that
  return 0, so the command shapes, argument order and step ordering are
  exercised but Apple's answer is not. `scripts/verify-release.sh
  --require-notarized` reports PASS in the harness only because those two were
  stubbed; against the real tools on the same locally built artifacts it
  correctly reports `has no stapled notarization ticket` and exits 1 (verified).
  `release.sh` refuses to run without the notarization credentials, so none of
  this can be skipped silently.
- **Release publication.** `gh release create` was a stub: its arguments (the
  generated notes, `--verify-tag`, the two verified DMG paths) were checked, but
  nothing was published, and the draft-then-publish asset ordering is GitHub's
  behaviour rather than something observed here. This branch carries no tag.
- **A signed build on a hosted runner.** `brew install xcodegen`, the runner's
  macOS/Xcode versions and a real `security` keychain import have not executed
  on CI; the harness substituted stubs for the first and third.

### The real notarization run — 2026-12-02

Run locally with `./scripts/release.sh --arch all` and live App Store Connect
credentials (API key `B3PG5A5Z67`, issuer `b180e9a5-…`; the key is the owner's, not
committed). **Four submissions, all `Accepted`:**

| Submitted | Submission id | Status |
| --- | --- | --- |
| `Tempered-0.1.0-arm64.zip` (the `.app`) | — | Accepted |
| `Tempered-0.1.0-x86_64.zip` (the `.app`) | — | Accepted |
| `Tempered-0.1.0-arm64.dmg` | — | Accepted |
| `Tempered-0.1.0-x86_64.dmg` | `c57920db-0d44-4974-90df-23117cc33861` | Accepted |

Verified for **both** shipped DMGs, not just the app inside them:

```
identity:     Authority=Developer ID Application: Adrian Alfred Bonpin (RYYQYRYY9T)
              TeamIdentifier=RYYQYRYY9T
runtime:      hardened (flags=…runtime)
Timestamp=    Dec 2, 2026 at 18:43
entitlements: none (minimal verified set: empty)
ticket:       stapled (xcrun stapler validate)   → "The staple and validate action worked!"
gatekeeper:   accepted for execution / accepted for opening (spctl --assess)
```

`verify-release: PASS — notarization ticket stapled and accepted by Gatekeeper`.
Artifacts: `Tempered-0.1.0-arm64.dmg` (3.0 MB), `Tempered-0.1.0-x86_64.dmg` (3.2 MB).

**What this closes:** App Store Connect acceptance, notarization, stapling and
Gatekeeper acceptance are now observed facts, so the criterion's "a download runs
without Gatekeeper complaints" is proven for a local run.

### The first tag: `v0.1.0`, and what the hosted runner proved

Tag `v0.1.0` was pushed and `.github/workflows/release.yml` ran on a hosted macOS
runner with the seven secrets seeded. **Steps 1–8 passed**, which settles the step
that had never executed before:

```
✓ Import the Developer ID certificate into a throwaway keychain
✓ Prepare the notarization API key
```

So the `.p12` really imports into a throwaway keychain on a runner, and the API key
really authenticates from there. The build step then got through **arm64
completely** (archive → sign → notarize the `.app` → staple → DMG → sign → notarize
the DMG → staple) and through the **x86_64 `.app`**, and then hung:

```
10:53:52  ==> [x86_64] notarize and staple the disk image
10:53:52  Conducting pre-submission checks for Tempered-0.1.0-x86_64.dmg …
12:16:50  ##[error]The operation was canceled.   ← 83 minutes, no submission id
```

The job's own `timeout-minutes: 90` killed it. **The cause was ours, not Apple's
alone:** `notarize()` called `notarytool submit --wait` with no `--timeout`, so an
upload Apple accepted but never answered blocked forever. Fixed in `scripts/release.sh`:

- `--wait --timeout 20m` (overridable with `NOTARY_WAIT_TIMEOUT`) bounds the wait;
- the retry reads the **verdict** out of the answer rather than trusting the exit
  status, because `--timeout` ends the command while the service keeps processing,
  so a timed-out submit can still exit 0;
- one retry, then a bounded failure that says re-running is safe (the upload is
  idempotent);
- `release.yml`'s `timeout-minutes` raised 90 → 150 to leave room for a retry.

Verified against stubs: hangs-then-Accepted retries once and succeeds; never-Accepted
dies with the message; nonzero-exit-but-Accepted still succeeds.

### What is still unproven

Release publication **by the workflow** (`gh release create` with the generated
notes). The `v0.1.0` release itself was published by hand from the locally notarized
and stapled DMGs, and the uploaded assets were downloaded back and their staples
revalidated — so the artifact is proven; the workflow's final publish step is not,
and the next tag is what exercises it.
