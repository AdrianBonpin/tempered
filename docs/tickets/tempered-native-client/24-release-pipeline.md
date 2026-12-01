# 24: Release pipeline

**What to build:** A download runs without Gatekeeper complaints: two single-arch DMGs (aarch64 and x86_64), Developer-ID signed with hardened runtime and the minimal verified entitlement set, notarized via notarytool, stapled, published as a GitHub Release with notes — and the bundle identifier settled with the owner before the first signed build.

**Type:** infra

**Blocked by:** 01, 02

**Seams:** None of the six — release verification follows the prior-art pattern: assert Authority=Developer ID Application; ad-hoc-looking builds fail.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/6
**Tracker state:** in_progress
**Status:** in_progress

- [ ] The bundle identifier and display name are decided with the owner (open question 1) and used consistently
- [ ] A release workflow builds both arches, signs with hardened runtime, notarizes, staples, and publishes the DMGs with release notes
- [ ] Verification asserts Authority=Developer ID Application on both artifacts; an ad-hoc-looking build fails the pipeline
- [ ] Entitlements are the minimal verified set (open question 4) — the WKWebView set is absent unless proven needed
- [ ] All seven Apple secrets live only in CI variables; nothing secret is committable
