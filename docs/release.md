# Release

A release is two single-arch disk images, built with no hand-run steps:

| Artifact | Architecture |
| --- | --- |
| `Tempered-<version>-arm64.dmg` | aarch64 — Apple silicon |
| `Tempered-<version>-x86_64.dmg` | x86_64 — Intel |

Each one is archived with `xcodebuild archive` for its own architecture, signed
with a Developer ID Application identity under the hardened runtime and a secure
timestamp, notarized with `xcrun notarytool` using an App Store Connect API key,
stapled, verified, and only then published as a GitHub Release with notes.

[`.github/workflows/release.yml`](../.github/workflows/release.yml) is the CI entry
point; the work itself is in `scripts/release.sh`, so the same pipeline runs on a
maintainer's Mac.

- [Cut a release](#cut-a-release)
- [Secrets](#secrets)
- [Check a download yourself](#check-a-download-yourself)
- [Build signed artifacts locally](#build-signed-artifacts-locally)
- [Entitlements](#entitlements)

## Cut a release

```sh
git checkout prod && git pull
git tag v0.2.1             # the marketing version, as in project.yml
git push origin v0.2.1     # fires the Release workflow
```

Or run it by hand: **Actions → Release → Run workflow**, with the existing tag as
the input. The workflow never creates a tag, refuses a tag that does not exist, and
publishes only artifacts it has already verified.

## Secrets

The seven Apple credentials live only in repository Actions secrets. They are read
from `secrets.*` into environment variables and never written into a file in the
tree, echoed into a log, or interpolated into a shell command line;
`scripts/require-release-secrets.sh` fails the job before anything is compiled when
one is missing, and prints only their names.

| Secret | What it is |
| --- | --- |
| `APPLE_CERTIFICATE` | base64 of the Developer ID Application `.p12` |
| `APPLE_CERTIFICATE_PASSWORD` | the password that `.p12` was exported with |
| `APPLE_SIGNING_IDENTITY` | `Developer ID Application: Name (TEAMID)` |
| `KEYCHAIN_PASSWORD` | any throwaway password for the temporary keychain |
| `APPLE_API_KEY` | App Store Connect API Key ID |
| `APPLE_API_ISSUER` | App Store Connect issuer UUID |
| `APPLE_API_KEY_CONTENT` | contents of `AuthKey_<KeyID>.p8` |

## Check a download yourself

No secret is needed to verify a published artifact:

```sh
./scripts/verify-release.sh --require-notarized ~/Downloads/Tempered-0.2.1-arm64.dmg
```

It asserts `Authority=Developer ID Application` — never the ad-hoc `-` that also
passes `codesign --verify` — plus the hardened runtime and secure timestamp on the
app, an empty entitlement set, the single architecture the filename claims, a
stapled notarization ticket, and that Gatekeeper accepts the download.

## Build signed artifacts locally

```sh
export APPLE_SIGNING_IDENTITY="Developer ID Application: Name (TEAMID)"
export APPLE_API_KEY=... APPLE_API_ISSUER=... APPLE_API_KEY_PATH=.../AuthKey_....p8
./scripts/release.sh                    # both arches, notarized and stapled

./scripts/release.sh --skip-notarize    # signed only; needs no App Store key
```

`--skip-notarize` exists to exercise the pipeline without Apple's service. Its
artifacts pass the Developer ID assertions but carry no notarization ticket, so they
are not publishable.

**Never publish an artifact `scripts/verify-release.sh` has not passed.** There is
no flag that turns the assertion off.

## Entitlements

Tempered's entitlement set is deliberately empty:
[`Signing/Tempered.entitlements`](../Signing/Tempered.entitlements) records why each
candidate entitlement is absent (no WebView, no sandbox, no JIT, no plugin loading),
and the verification fails on any entitlement key it was not told to expect.

Adding an entitlement is a reviewed decision in two places, not a one-line change.
