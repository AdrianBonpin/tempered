# Security policy

## Supported releases

Tempered is in pre-release (v1 has not shipped). While that is true, **only the
latest release is supported**: security fixes land there and are not backported
to older builds. Once v1 is out, this section will say so explicitly, and until
then a build fetched from anywhere other than this repository's Releases page
should be treated as unsupported.

Pre-release builds are Developer ID signed, notarized, and stapled. You can check
what you are about to run:

```sh
codesign -dv --verbose=2 /Applications/Tempered.app 2>&1 | grep Authority
spctl --assess --type execute --verbose /Applications/Tempered.app
```

The signature must show `Authority=Developer ID Application`. An ad-hoc signature
(`Authority=` empty or `-`) is not a Tempered release, whatever it looks like.

## How to report a vulnerability

**Please report privately through GitHub's private security advisory:**

<https://github.com/AdrianBonpin/tempered/security/advisories/new>

Do not open a public issue, pull request, or discussion for a vulnerability, and
do not describe it in a place that can be read before a fix exists.

A useful report includes:

- What you can do that you should not be able to — the impact, in one sentence.
- The Tempered version or build (Releases page, or the app's About window) and
  the macOS version.
- The keyboard and firmware involved: stock ZMK with ZMK Studio, the
  `danielsvane/zmk@customkeyboards` fork, a Temper, or Demo Mode.
- Reproduction steps, and a proof of concept if you have one.
- Anything you tried that did not work, if it narrows the cause.

## What to expect

- Acknowledgement of the report as soon as possible, typically within a week.
- An assessment of severity and a decision on the fix, shared with you before
  anything is published.
- Credit in the advisory when it is published, unless you ask to stay anonymous.

Please give a fix a reasonable window before disclosing publicly; this is a
single-maintainer project, and coordinated disclosure is the only workable
arrangement.

## In scope

- The Tempered app: transport handling (BLE via CoreBluetooth, USB CDC-ACM via
  IOKit), frame codec, RPC client behaviour, and the editor's write paths.
- Handling of hostile or malformed input — from a device (unexpected frames,
  oversized payloads, `MSG_DECODE_FAILED` conditions) or from a keyboard
  document being imported (the JSON import path must never apply a partial or
  unvalidated change).
- The release pipeline and the artefacts it produces: signing, notarization,
  stapling, and anything that could let a build that is not Developer ID signed
  pass as a release.
- Accidental disclosure of the signing secrets (they live only in CI variables).

## Out of scope

- **ZMK firmware itself.** Tempered is a client; the protocol is unchanged. Report
  firmware issues upstream: `zmkfirmware/zmk` for upstream, `danielsvane/zmk` for
  the `customkeyboards` fork. Their security advisories belong in their repos.
- **Third-party dependencies** (SwiftProtobuf, XcodeGen, Apple frameworks).
  Report those upstream; tell us only if Tempered uses them in a way that makes
  their issue exploitable here.
- Issues that require physical access to the Mac, or that require the user to
  install a keyboard they already know is malicious. (Malformed traffic from a
  device is in scope — crash or hang behaviour is the bug there.)
- Missing hardening that has no demonstrated impact, and reports produced only by
  a scanner without a working reproduction.

## What Tempered does not do

No telemetry, no accounts, no analytics, no network services, no auto-update
mechanism in v1. Tempered talks to a keyboard over a local transport and to
nothing else, so a report about data leaving the machine is either a serious bug
or a misunderstanding of the architecture — both worth knowing about.
