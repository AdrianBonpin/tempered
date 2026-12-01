# 24: Release pipeline

**What to build:** A download runs without Gatekeeper complaints: two single-arch DMGs (aarch64 and x86_64), Developer-ID signed with hardened runtime and the minimal verified entitlement set, notarized via notarytool, stapled, published as a GitHub Release with notes — and the bundle identifier settled with the owner before the first signed build.

**Type:** infra

**Blocked by:** 01, 02

**Seams:** None of the six — release verification follows the prior-art pattern: assert Authority=Developer ID Application; ad-hoc-looking builds fail.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/6
**Tracker state:** in_review
**Status:** done

- [x] The bundle identifier and display name are decided with the owner (open question 1) and used consistently
- [x] A release workflow builds both arches, signs with hardened runtime, notarizes, staples, and publishes the DMGs with release notes
- [x] Verification asserts Authority=Developer ID Application on both artifacts; an ad-hoc-looking build fails the pipeline
- [x] Entitlements are the minimal verified set (open question 4) — the WKWebView set is absent unless proven needed
- [x] All seven Apple secrets live only in CI variables; nothing secret is committable

## What landed

| File | Role |
| --- | --- |
| `.github/workflows/release.yml` | Separate workflow (CI untouched). Tag push `v*` and manual dispatch; thin wrapper around the scripts below. |
| `scripts/release.sh` | The pipeline itself: per arch, `xcodebuild archive` → Developer ID sign (`--options runtime --timestamp`) → verify → notarize + staple the `.app` → build the DMG → sign the DMG → notarize + staple the DMG → verify. Writes the verified DMG paths to `.build/release/artifacts.txt`. |
| `scripts/verify-release.sh` | The release assertion, usable with no secret on any `.app` or `.dmg` a maintainer downloads. |
| `scripts/require-release-secrets.sh` | Fail-closed credential check; prints secret **names** only. |
| `Signing/Tempered.entitlements` | The minimal verified set: empty, with the reasoning for each absent candidate entitlement in the file. |
| `project.yml` | `CODE_SIGN_ENTITLEMENTS`, `ENABLE_HARDENED_RUNTIME: YES`. Signing identity stays ad-hoc for local builds; `release.sh` overrides it on the `xcodebuild` command line. |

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

**Secrets.** Read from `secrets.*` exactly once each, into environment variables,
never interpolated into a `run:` body: `APPLE_CERTIFICATE`,
`APPLE_CERTIFICATE_PASSWORD`, `APPLE_SIGNING_IDENTITY`, `KEYCHAIN_PASSWORD`,
`APPLE_API_KEY`, `APPLE_API_ISSUER`, `APPLE_API_KEY_CONTENT`.

**Trigger.** There is no version tag yet. Cutting one:

```sh
git checkout prod && git pull
git tag v0.1.0 && git push origin v0.1.0
```

or **Actions → Release → Run workflow** with `tag: v0.1.0`. The workflow refuses
a tag that does not exist and never creates one.

## Verified locally (macOS 26 host, Xcode 27.2, Swift 6.4.2, xcodegen 2.49.0)

Signed with the Developer ID identity that exists on this machine
(`Developer ID Application: Adrian Alfred Bonpin (RYYQYRYY9T)`), into a
throwaway output directory.

- Both archives build: `Tempered-arm64.xcarchive` (`Mach-O 64-bit executable
  arm64`) and `Tempered-x86_64.xcarchive` (`Mach-O 64-bit executable x86_64`).
- Both DMGs are produced and mount, containing `Tempered.app` and the
  `/Applications` symlink.
- **PASS direction** — `scripts/verify-release.sh` on the signed artifacts:

  ```
  Authority=Developer ID Application: Adrian Alfred Bonpin (RYYQYRYY9T)
  TeamIdentifier=RYYQYRYY9T
  CodeDirectory … flags=0x10000(runtime)
  Timestamp=Dec 1, 2026 at 22:06:43
  entitlements: none (minimal verified set: empty)
  arch:       arm64 (single-arch, as expected)
  ```

  and the same `Authority=` line on `Tempered-0.1.0-arm64.dmg` and on both
  `x86_64` artifacts. Exit 0.
- **FAIL direction** — the same script on the ad-hoc (`CODE_SIGN_IDENTITY "-"`)
  debug build, and on a DMG ad-hoc signed with `-`:

  ```
  Signature=adhoc
  TeamIdentifier=not set
  (no Authority= line)
  verify-release: FAIL: … carries no Authority= line (ad-hoc, or a signature with no named identity)
  ```

  exit 1 in both cases. An unsigned DMG fails earlier, at
  `codesign --verify` (`code object is not signed at all`). Ad-hoc-looking
  builds do not pass.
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
- `./scripts/check.sh` exits 0 (generate + build + unit tests; no regression).

## Not verified here, and why

- **Notarization and stapling against Apple's service.** No App Store Connect
  API key exists on this machine, so `xcrun notarytool submit` and
  `xcrun stapler staple` have never run against Apple. The command shapes,
  credential handling (a `.p8` written to a private temp path, key ID and issuer
  passed as arguments) and ordering are exercised only up to the point where the
  service would be contacted. `scripts/verify-release.sh --require-notarized`
  has likewise never seen a real ticket, so `stapler validate` and `spctl`
  acceptance are unproven; locally that path is reported as `NOT CHECKED`.
  `release.sh` refuses to run without the notarization credentials, so this
  cannot be skipped silently.
- **Release publication.** `gh release create` (notes, `--verify-tag`, asset
  upload order) has not run: there is no tag, and this branch is not pushed.
- **A signed build on a hosted runner.** The keychain import and the
  certificate-provides-the-identity check are prior art from gridline and are
  plain `security` calls, but they have not executed on this repo's CI.

The first real `v*` tag is the test for the three items above; nothing else in
the pipeline is unproven.
