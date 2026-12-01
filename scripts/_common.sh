#!/usr/bin/env bash
# Shared configuration for Tempered's gate scripts. Sourced, never executed.
#
# Every gate is one script, run from anywhere:
#   scripts/generate.sh  SETUP      regenerate Tempered.xcodeproj from project.yml
#   scripts/build.sh     TYPECHECK  compile the app (and both test bundles)
#   scripts/test.sh      TEST       unit tests (TemperedTests)
#   scripts/ui-test.sh   E2E        XCUITest placeholder (needs a GUI session)
#   scripts/check.sh     all of SETUP + BUILD + TEST
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="$REPO_ROOT/Tempered.xcodeproj"
SCHEME="Tempered"
CONFIG="${CONFIG:-Debug}"
DESTINATION="${DESTINATION:-platform=macOS}"

require_tool() {
    if ! command -v "$1" >/dev/null 2>&1; then
        echo "error: '$1' not found on PATH (install with: brew install $2)" >&2
        exit 1
    fi
}

require_project() {
    if [[ ! -d "$PROJECT" ]]; then
        echo "error: $PROJECT is missing; run scripts/generate.sh first" >&2
        exit 1
    fi
}

# ---------------------------------------------------------------------------
# DerivedData: never inside the checkout
# ---------------------------------------------------------------------------
# Build products live outside the repository on purpose. On a Mac the checkout
# often sits in ~/Documents, which macOS protects (TCC,
# kTCCServiceSystemPolicyDocumentsFolder): an app launched from a bundle in
# ~/Documents trips that consent prompt as soon as it reads its own resources —
# and the prompt has nothing to do with anything the app actually does.
# ~/Library/Caches is not a TCC-protected location, so the app runs unprompted.
#
# Each checkout gets its own directory, keyed by its own path: several worktrees
# build in parallel on this machine and must not share (or corrupt) one
# DerivedData. The key is the path hash, so two worktrees that happen to share a
# directory name still diverge.
#
# Override with DERIVED_DATA=/some/path (CI may want a temp dir).
_derived_data_key() {
    local hash
    hash="$(printf '%s' "$REPO_ROOT" | shasum -a 256 | cut -c1-12)"
    printf '%s' "DerivedData-$(basename "$REPO_ROOT")-$hash"
}

DERIVED_DATA="${DERIVED_DATA:-$HOME/Library/Caches/Tempered/$(_derived_data_key)}"

# ---------------------------------------------------------------------------
# Local development signing identity
# ---------------------------------------------------------------------------
# Ad-hoc signing (CODE_SIGN_IDENTITY="-", project.yml's default) reduces the
# app's designated requirement to a bare `cdhash H"..."` and leaves
# TeamIdentifier unset. The cdhash changes on every rebuild, so macOS TCC cannot
# match a permission granted to the previous build of the same app and re-prompts
# for it — for a locally built app, every single time.
#
# Signing local builds with a real development identity anchors the designated
# requirement to the certificate's team instead, which survives rebuilds: grant
# the folder once and TCC keeps honouring it.
#
# Preference order, and why:
#   1. "Apple Development" — Xcode's normal identity for local Debug builds.
#   2. "Developer ID Application" — works the same way for local runs when it is
#      the only identity in the keychain.
#   3. ad-hoc — the fallback that keeps CI and fresh machines (no certificate at
#      all) building. It is the only path available there.
#
# This is local development signing only. Release artifacts need Developer ID
# plus hardened runtime and are verified by the release pipeline (ticket 24);
# nothing here changes what releases are signed with.
#
# Override with TEMPERED_CODE_SIGN_IDENTITY:
#   auto | unset     detect as above (the default)
#   none | -         force the ad-hoc fallback — this is how the fallback is tested
#   <identity>       use exactly that identity, e.g. "Apple Development: me (TEAM)"
_identity_named() {
    # "$1" is the prefix ("Apple Development"), "$2" the identities listing.
    # Lines look like: 1) ABCDEF... "Apple Development: me@example.com (TEAM123)".
    # Prints the quoted name without the quotes.
    local prefix="$1" listing="$2" line name
    while IFS= read -r line; do
        name="${line#*\"}"
        name="${name%\"}"
        case "$name" in
            "$prefix: "*) printf '%s' "$name"; return 0 ;;
        esac
    done <<< "$listing"
    return 1
}

resolve_local_sign_identity() {
    case "${TEMPERED_CODE_SIGN_IDENTITY:-auto}" in
        auto) ;;
        none | -) printf '%s' "-"; return 0 ;;
        *) printf '%s' "$TEMPERED_CODE_SIGN_IDENTITY"; return 0 ;;
    esac

    local listing="" identity=""
    if command -v security >/dev/null 2>&1; then
        listing="$(security find-identity -v -p codesigning 2>/dev/null || true)"
    fi
    if identity="$(_identity_named "Apple Development" "$listing")"; then
        printf '%s' "$identity"
    elif identity="$(_identity_named "Developer ID Application" "$listing")"; then
        printf '%s' "$identity"
    else
        printf '%s' "-"
    fi
}

LOCAL_SIGN_IDENTITY="$(resolve_local_sign_identity)"

# One line per gate run, so the log says which identity signed the build.
describe_local_build() {
    local identity_note
    if [[ "$LOCAL_SIGN_IDENTITY" == "-" ]]; then
        identity_note="ad-hoc (no development identity found; local Debug only)"
    else
        identity_note="$LOCAL_SIGN_IDENTITY"
    fi
    echo "==> signing identity: $identity_note"
    echo "==> derived data:     $DERIVED_DATA"
}

xcodebuild_run() {
    xcodebuild \
        -project "$PROJECT" \
        -scheme "$SCHEME" \
        -configuration "$CONFIG" \
        -destination "$DESTINATION" \
        -derivedDataPath "$DERIVED_DATA" \
        TEMPERED_LOCAL_SIGN_IDENTITY="$LOCAL_SIGN_IDENTITY" \
        "$@"
}
