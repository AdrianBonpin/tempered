#!/usr/bin/env bash
#
# Assert that a Tempered release artifact is really Developer-ID signed — not
# ad-hoc signed with something that merely looks like a signature. Ticket 24;
# spec "Release" constraint; prior art: gridline's
# scripts/verify-macos-artifacts.sh.
#
# The spec's rule is precise: verification asserts `Authority=Developer ID
# Application`, never an ad-hoc `-`. An ad-hoc build passes `codesign --verify`
# perfectly well, which is exactly why that is not the assertion. What this
# script therefore reads from `codesign -dv --verbose=4` is the *authority*, and
# an ad-hoc signature prints no `Authority=` line at all (it prints
# `Signature=adhoc` and `TeamIdentifier=not set`) — both shapes fail here.
#
# Two callers:
#   * `scripts/release.sh` runs it on every artifact it builds, before anything
#     is uploaded, so a failed verification cannot be followed by a publish;
#   * a maintainer runs it on a downloaded DMG or a mounted .app to check a
#     release without needing any secret:
#       scripts/verify-release.sh ~/Downloads/Tempered-0.1.0-arm64.dmg
#       scripts/verify-release.sh --require-notarized /Volumes/Tempered/Tempered.app
#
# Usage:
#   scripts/verify-release.sh [options] PATH...
#
#   PATH                         a `.app` bundle or a `.dmg` disk image
#   --arch ARCH                  assert the .app's Mach-O is single-arch ARCH
#                                (arm64 | x86_64)
#   --require-notarized          also assert a stapled notarization ticket and
#                                that Gatekeeper accepts the artifact. This
#                                contacts nothing: it reads the ticket that must
#                                already be there.
#   --allow-entitlement KEY      accept KEY in the .app's entitlements. Repeat
#                                for each. The default is none, because
#                                Tempered's minimal verified set is empty
#                                (Signing/Tempered.entitlements, open question 4).
#   -h, --help                   this text
#
# Exit status: 0 = every artifact passed, 1 = a check failed, 2 = usage error.
#
# There is deliberately no flag that downgrades a check. `--require-notarized`
# only ever adds assertions; the Developer ID authority assertion cannot be
# switched off.

set -uo pipefail

self_dir="$(cd "$(dirname "$0")" && pwd)"
repo_root="$(cd "$self_dir/.." && pwd)"

# Retries exist only for the two checks that can lag Apple's caches right after
# stapling. A retry is a delay, not a downgrade: every attempt must pass.
attempts="${TEMPERED_VERIFY_ATTEMPTS:-5}"
retry_delay="${TEMPERED_VERIFY_DELAY:-20}"

require_notarized=0
expect_arch=""
allowed_entitlements=()
targets=()
work_dir=""

usage() {
    cat >&2 <<'EOF'
usage: scripts/verify-release.sh [--arch arm64|x86_64] [--require-notarized]
                                 [--allow-entitlement KEY] PATH...
EOF
}

die() { printf 'verify-release: FAIL: %s\n' "$*" >&2; exit 1; }
say() { printf '%s\n' "$*"; }
warn() { printf 'verify-release: %s\n' "$*" >&2; }

cleanup() { [ -n "$work_dir" ] && rm -rf "$work_dir"; return 0; }
trap cleanup EXIT

while [ "$#" -gt 0 ]; do
    case "$1" in
        --arch) expect_arch="${2:-}"; shift 2 || { usage; exit 2; } ;;
        --arch=*) expect_arch="${1#*=}"; shift ;;
        --require-notarized) require_notarized=1; shift ;;
        --allow-entitlement) allowed_entitlements+=("${2:-}"); shift 2 || { usage; exit 2; } ;;
        --allow-entitlement=*) allowed_entitlements+=("${1#*=}"); shift ;;
        -h | --help) usage; exit 0 ;;
        --) shift; while [ "$#" -gt 0 ]; do targets+=("$1"); shift; done ;;
        -*) warn "unknown argument: $1"; usage; exit 2 ;;
        *) targets+=("$1"); shift ;;
    esac
done

if [ "${#targets[@]}" -eq 0 ]; then
    warn "no artifact given"
    usage
    exit 2
fi

case "$expect_arch" in
    '' | arm64 | x86_64) ;;
    *) warn "unsupported --arch '${expect_arch}' (want arm64 or x86_64)"; exit 2 ;;
esac

case "$attempts" in
    '' | *[!0-9]*) die "TEMPERED_VERIFY_ATTEMPTS must be a positive integer" ;;
esac
[ "$attempts" -ge 1 ] || die "TEMPERED_VERIFY_ATTEMPTS must be at least 1"

# These ship with macOS. A missing one means this is not a macOS verification
# host (or PATH is broken), so fail rather than silently skip a check.
for tool in codesign plutil spctl xcrun lipo mktemp paste; do
    command -v "$tool" >/dev/null 2>&1 || die "required tool '$tool' is not on PATH"
done

work_dir="$(mktemp -d -t tempered-verify)" || die "could not create a scratch directory"

retry() {
    local what="$1"
    shift
    local attempt rc
    for ((attempt = 1; attempt <= attempts; attempt++)); do
        "$@"
        rc=$?
        [ "$rc" -eq 0 ] && return 0
        if [ "$attempt" -lt "$attempts" ]; then
            warn "  ${what} failed (attempt ${attempt}/${attempts}); retrying in ${retry_delay}s"
            sleep "$retry_delay"
        fi
    done
    warn "  ${what} still failing after ${attempts} attempt(s)"
    return 1
}

# ---- the signature assertions, shared by .app and .dmg ---------------------
# `codesign -dv --verbose=4` writes its report to stderr, so it is captured in a
# file the caller reuses. Sets `sig_report`.
sig_report=""

read_signature() {
    local target="$1"
    sig_report="$work_dir/signature-$(basename "$target").txt"
    codesign -dv --verbose=4 "$target" >/dev/null 2>"$sig_report" && return 0
    # A file that exists but carries no signature: codesign exits non-zero and
    # still leaves a usable (empty Authority) report. Fall through so the
    # assertions below fail with a message naming the real problem.
    [ -s "$sig_report" ]
}

assert_developer_id() {
    local target="$1"
    read_signature "$target" ||
        die "codesign found no signature at all on ${target}"

    local authority
    authority="$(grep -m1 '^Authority=' "$sig_report" || true)"
    if [ -z "$authority" ]; then
        # An ad-hoc signature has no Authority line at all — this is the
        # "ad-hoc-looking build" the pipeline must never publish.
        warn "  the signature report was:"
        sed 's/^/      /' "$sig_report" >&2
        die "${target} carries no Authority= line (ad-hoc, or a signature with no named identity)"
    fi
    if ! printf '%s\n' "$authority" | grep -q '^Authority=Developer ID Application'; then
        warn "  the signature report was:"
        sed 's/^/      /' "$sig_report" >&2
        die "${target} is signed by '${authority#Authority=}', not by a Developer ID Application identity"
    fi
    if grep -q '^Authority=-' "$sig_report"; then
        die "${target} reports Authority=- , the placeholder left by an ad-hoc signature"
    fi
    if grep -q '^Signature=adhoc' "$sig_report"; then
        die "${target} is ad-hoc signed (Signature=adhoc); it cannot be notarized or trusted"
    fi
    if grep -q '^TeamIdentifier=not set' "$sig_report"; then
        die "${target} has TeamIdentifier=not set, so its signature is not a Developer ID one"
    fi

    say "  identity:   ${authority}"
    local team
    team="$(grep -m1 '^TeamIdentifier=' "$sig_report" || true)"
    [ -n "$team" ] && say "  ${team}"
}

assert_secure_timestamp() {
    local target="$1"
    if ! grep -q '^Timestamp=' "$sig_report"; then
        warn "  the signature report was:"
        sed 's/^/      /' "$sig_report" >&2
        die "${target} has no secure signing timestamp; notarization requires one"
    fi
    say "  $(grep -m1 '^Timestamp=' "$sig_report")"
}

# ---- the .app assertions ---------------------------------------------------
verify_app() {
    local target="$1"
    [ -d "$target" ] || die "application bundle not found: ${target}"
    say ">> ${target}"

    # 1. The seal is intact: the bundle, its nested code and its resources.
    codesign --verify --deep --strict --verbose=2 "$target" 2>&1 | sed 's/^/    /' ||
        die "codesign --verify rejected ${target} (broken or missing signature)"

    # 2. It is Developer ID signed, not ad-hoc.
    assert_developer_id "$target"

    # 3. Hardened runtime is on, which is an option on the signature itself —
    #    not an entitlement, so the empty entitlements file proves nothing
    #    about it.
    if ! grep -q 'flags=.*runtime' "$sig_report"; then
        warn "  the signature report was:"
        sed 's/^/      /' "$sig_report" >&2
        die "${target} is not signed with the hardened runtime (flags=…runtime)"
    fi
    say "  runtime:    hardened (flags=…runtime)"
    assert_secure_timestamp "$target"

    # 4. Entitlements are the minimal verified set — empty unless allowed here.
    local ents_plist="$work_dir/entitlements.plist"
    codesign -d --entitlements :- "$target" 2>/dev/null | sed -n '/<?xml/,$p' >"$ents_plist"
    if [ ! -s "$ents_plist" ]; then
        printf '<plist version="1.0"><dict/></plist>\n' >"$ents_plist"
    fi
    local ents_json keys key allowed ok unexpected=()
    ents_json="$(plutil -convert json -o - "$ents_plist" 2>/dev/null)" ||
        die "could not parse the entitlements of ${target}"
    keys="$(printf '%s' "$ents_json" | grep -o '"[^"]*"[[:space:]]*:' | sed 's/"//g; s/[[:space:]]*:$//' | sort)"
    for key in $keys; do
        ok=0
        for allowed in ${allowed_entitlements+"${allowed_entitlements[@]}"}; do
            [ "$key" = "$allowed" ] && ok=1
        done
        [ "$ok" -eq 1 ] || unexpected+=("$key")
    done
    if [ "${#unexpected[@]}" -gt 0 ]; then
        die "${target} carries entitlements outside the minimal verified set: ${unexpected[*]}. Prove the app needs them, then add them to Signing/Tempered.entitlements and to the allow-list in this script."
    fi
    if [ -n "$keys" ]; then
        say "  entitlements: $(printf '%s' "$keys" | paste -sd, - | sed 's/,/, /g') (explicitly allowed)"
    else
        say "  entitlements: none (minimal verified set: empty)"
    fi

    # 5. Single-arch, as each DMG claims to be.
    if [ -n "$expect_arch" ]; then
        local binary archs
        binary="$(plutil -extract CFBundleExecutable raw -o - "$target/Contents/Info.plist" 2>/dev/null)"
        [ -n "$binary" ] && [ -f "$target/Contents/MacOS/$binary" ] ||
            die "cannot find the executable inside ${target}"
        archs="$(lipo -archs "$target/Contents/MacOS/$binary" 2>/dev/null)" ||
            die "cannot read the architecture of ${target}/Contents/MacOS/${binary}"
        if [ "$archs" != "$expect_arch" ]; then
            die "${target} is '${archs}', not the single arch '${expect_arch}' this artifact claims"
        fi
        say "  arch:       ${archs} (single-arch, as expected)"
    fi

    if [ "$require_notarized" -eq 1 ]; then
        retry "stapler validate ${target}" xcrun stapler validate "$target" >/dev/null 2>&1 ||
            die "${target} has no stapled notarization ticket"
        say "  ticket:     stapled (xcrun stapler validate)"
        retry "spctl --assess --type execute ${target}" \
            spctl --assess --type execute --verbose=4 "$target" >/dev/null 2>&1 ||
            die "Gatekeeper rejected ${target} (not notarized with this build, or signed by an untrusted identity)"
        say "  gatekeeper: accepted for execution (spctl --assess --type execute)"
    else
        say "  notarized:  NOT CHECKED (pass --require-notarized to assert the staple and Gatekeeper)"
    fi
}

# ---- the .dmg assertions ---------------------------------------------------
verify_dmg() {
    local target="$1"
    [ -f "$target" ] || die "disk image not found: ${target}"
    say ">> ${target}"

    # The disk image is signed in its own right: that signature is what the
    # authority assertion below reads, and Gatekeeper assesses a downloaded
    # image as its own object.
    codesign --verify --strict --verbose=2 "$target" 2>&1 | sed 's/^/    /' ||
        die "codesign --verify rejected ${target} (unsigned disk image?)"

    assert_developer_id "$target"
    assert_secure_timestamp "$target"

    if [ "$require_notarized" -eq 1 ]; then
        retry "stapler validate ${target}" xcrun stapler validate "$target" >/dev/null 2>&1 ||
            die "${target} has no stapled notarization ticket"
        say "  ticket:     stapled (xcrun stapler validate)"
        retry "spctl --assess --type open ${target}" \
            spctl --assess --type open --context context:primary-signature --verbose=4 "$target" >/dev/null 2>&1 ||
            die "Gatekeeper rejected ${target} as a download"
        say "  gatekeeper: accepted for opening (spctl --assess --type open)"
    else
        say "  notarized:  NOT CHECKED (pass --require-notarized to assert the staple and Gatekeeper)"
    fi
}

for target in "${targets[@]}"; do
    case "$target" in
        *.app) verify_app "$target" ;;
        *.dmg) verify_dmg "$target" ;;
        *) die "not a .app bundle or a .dmg disk image: ${target}" ;;
    esac
done

say "verify-release: PASS — ${#targets[@]} artifact(s) Developer ID signed${expect_arch:+ (${expect_arch})}"
if [ "$require_notarized" -eq 1 ]; then
    say "verify-release: PASS — notarization ticket stapled and accepted by Gatekeeper"
fi
exit 0
