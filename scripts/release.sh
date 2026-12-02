#!/usr/bin/env bash
#
# Build Tempered's two single-arch release artifacts: archive → Developer ID
# sign with the hardened runtime → notarize → staple → verify. Ticket 24.
#
# This is the whole release pipeline; `.github/workflows/release.yml` is a thin
# wrapper that supplies the secrets and publishes what this script verified.
# Keeping the logic here means the same steps run on a maintainer's Mac, so they
# are testable outside CI.
#
# Per arch (arm64, then x86_64) the order is deliberate: nothing is notarized
# until it is signed and has passed `scripts/verify-release.sh`, and nothing is
# published that has not been verified after stapling. A failure anywhere stops
# the run, so a later step can never upload an earlier step's bad artifact.
#
#   1. xcodebuild archive            single-arch .xcarchive for that ARCHS
#   2. ditto the .app out            the archive's Products/Applications
#   3. codesign --force --options runtime --timestamp
#   4. verify-release.sh             Authority=Developer ID Application, hardened
#                                    runtime, timestamp, minimal entitlements, arch
#   5. notarytool submit the .app    (zipped) and staple the ticket into the .app
#   6. hdiutil create                Tempered-<version>-<arch>.dmg
#   7. codesign the .dmg             a disk image is signed as its own object;
#                                    Gatekeeper assesses the download, not just
#                                    the app inside it
#   8. notarytool submit the .dmg    and staple the ticket into the image
#   9. verify-release.sh --require-notarized on both artifacts
#
# Usage:
#   scripts/release.sh [options]
#
#   --arch arm64|x86_64|all   which artifacts to build (default: all)
#   --output DIR              where artifacts land (default: .build/release)
#   --skip-notarize           sign, package and verify, but do not talk to
#                             Apple. Produces artifacts that are signed yet
#                             NOT publishable — for proving the local pipeline
#                             when no App Store Connect API key is available.
#                             The workflow never passes this.
#   -h, --help                this text
#
# Environment:
#   APPLE_SIGNING_IDENTITY    required. "Developer ID Application: Name (TEAMID)"
#   APPLE_API_KEY             App Store Connect API Key ID          (notarize)
#   APPLE_API_ISSUER          App Store Connect issuer UUID          (notarize)
#   APPLE_API_KEY_PATH        path to AuthKey_<KeyID>.p8             (notarize)
#   CONFIG                    build configuration (default: Release)
#   ARCHS_OVERRIDE            unused; archs come from --arch
#
# On success the two DMG paths are written, one per line, to
# <output>/artifacts.txt and echoed on stdout after a human-readable log — the
# workflow uploads exactly those paths.
#
# Exit status: 0 = both artifacts built, verified and stapled (or verified and
# deliberately un-notarized under --skip-notarize), 1 = something failed,
# 2 = usage error.

set -uo pipefail

self_dir="$(cd "$(dirname "$0")" && pwd)"
repo_root="$(cd "$self_dir/.." && pwd)"

PROJECT="$repo_root/Tempered.xcodeproj"
SCHEME="Tempered"
CONFIG="${CONFIG:-Release}"
ENTITLEMENTS="$repo_root/Signing/Tempered.entitlements"
TEAM_FALLBACK=""

archs=()
output="$repo_root/.build/release"
skip_notarize=0

usage() {
    cat >&2 <<'EOF'
usage: scripts/release.sh [--arch arm64|x86_64|all] [--output DIR] [--skip-notarize]
EOF
}

die() { printf 'release: FAIL: %s\n' "$*" >&2; exit 1; }
say() { printf '%s\n' "$*"; }
step() { printf '\n==> %s\n' "$*"; }

while [ "$#" -gt 0 ]; do
    case "$1" in
        --arch)
            case "${2:-}" in
                all) archs=(arm64 x86_64) ;;
                arm64 | x86_64) archs=("$2") ;;
                *) warn_arch="${2:-}"; printf 'release: unsupported --arch %s (want arm64, x86_64 or all)\n' "$warn_arch" >&2; exit 2 ;;
            esac
            shift 2 || { usage; exit 2; }
            ;;
        --arch=*)
            case "${1#*=}" in
                all) archs=(arm64 x86_64) ;;
                arm64 | x86_64) archs=("${1#*=}") ;;
                *) printf 'release: unsupported --arch %s (want arm64, x86_64 or all)\n' "${1#*=}" >&2; exit 2 ;;
            esac
            shift
            ;;
        --output) output="${2:-}"; shift 2 || { usage; exit 2; } ;;
        --output=*) output="${1#*=}"; shift ;;
        --skip-notarize) skip_notarize=1; shift ;;
        -h | --help) usage; exit 0 ;;
        *) printf 'release: unknown argument %s\n' "$1" >&2; usage; exit 2 ;;
    esac
done

[ "${#archs[@]}" -gt 0 ] || archs=(arm64 x86_64)

mkdir -p "$output" || die "cannot create output directory ${output}"
output="$(cd "$output" && pwd)" || die "cannot resolve output directory ${output}"

# ---- tools -----------------------------------------------------------------
for tool in xcodebuild xcodegen codesign ditto hdiutil lipo plutil xcrun; do
    command -v "$tool" >/dev/null 2>&1 || die "'$tool' is not on PATH"
done
[ -f "$ENTITLEMENTS" ] || die "entitlements file missing: $ENTITLEMENTS"

# ---- credentials: fail closed, before a single file is compiled ------------
step "Check release credentials"
identity="${APPLE_SIGNING_IDENTITY:-}"
if [ -z "$identity" ]; then
    "$self_dir/require-release-secrets.sh" APPLE_SIGNING_IDENTITY >&2 ||
        die "APPLE_SIGNING_IDENTITY is required: a Tempered release is Developer ID signed"
fi
if [ "$skip_notarize" -eq 0 ]; then
    "$self_dir/require-release-secrets.sh" \
        APPLE_SIGNING_IDENTITY APPLE_API_KEY APPLE_API_ISSUER APPLE_API_KEY_PATH >&2 ||
        die "notarization credentials are required; a signed-but-unnotarized build is not a Tempered release"
    [ -f "${APPLE_API_KEY_PATH:-}" ] ||
        die "the notarization API key is not at \$APPLE_API_KEY_PATH (${APPLE_API_KEY_PATH:-unset})"
    say "    notarizing with the App Store Connect key at \$APPLE_API_KEY_PATH"
else
    say "    WARNING: --skip-notarize. The artifacts will be Developer ID signed but"
    say "    WARNING: NOT notarized and NOT publishable. This mode exists to prove the"
    say "    WARNING: local pipeline; the release workflow never uses it."
fi

# The team identifier is part of the identity string: "… (TEAMID)".
case "$identity" in
    *\(*\)) TEAM_FALLBACK="$(printf '%s' "$identity" | sed -n 's/.*(\([A-Z0-9]*\))[[:space:]]*$/\1/p')" ;;
esac

if ! security find-identity -v -p codesigning 2>/dev/null | grep -qF "$identity"; then
    die "the identity '${identity}' is not in any keychain on this machine (security find-identity -v -p codesigning)"
fi
say "    identity present in the keychain: ${identity}"
say "    entitlements: ${ENTITLEMENTS#"$repo_root"/} (minimal verified set)"

# ---- generate the project --------------------------------------------------
step "Generate ${PROJECT##*/} from project.yml"
( cd "$repo_root" && xcodegen generate --spec project.yml ) ||
    die "xcodegen generate failed"

work_dir="$output/work"
rm -rf "$work_dir"
mkdir -p "$work_dir" || die "cannot create work directory ${work_dir}"
artifacts_file="$output/artifacts.txt"
: >"$artifacts_file"

notarize() {
    local artifact="$1"
    local timeout="${NOTARY_WAIT_TIMEOUT:-20m}"
    local attempt output
    # `--wait` with no `--timeout` waits forever. Apple's notary service does
    # occasionally accept the upload and then never answer, and an unbounded
    # wait turns that into a dead job: the v0.1.0 release run sat on a DMG
    # submission for 83 minutes with no submission id and was killed by the job
    # timeout. So bound the wait — and do not trust the exit status alone,
    # because `--timeout` ends the command while the service keeps processing,
    # so a timed-out submit can still exit 0. Read the verdict out of the answer
    # instead, and treat anything that is not "Accepted" as retryable: the
    # upload is idempotent, so a retry costs a round trip, not a rebuild.
    for attempt in 1 2; do
        output=$(xcrun notarytool submit "$artifact" \
            --key "$APPLE_API_KEY_PATH" \
            --key-id "$APPLE_API_KEY" \
            --issuer "$APPLE_API_ISSUER" \
            --wait --timeout "$timeout" 2>&1) || true
        printf '%s\n' "$output"
        if grep -q '^ *status: *Accepted' <<<"$output"; then
            return 0
        fi
        if (( attempt == 1 )); then
            say "!! notarization of ${artifact##*/} did not come back Accepted within ${timeout}; submitting once more"
        fi
    done
    die "notarization of ${artifact##*/} did not come back Accepted within ${timeout} on either attempt; the upload is idempotent, so re-running the release is safe"
}

# ---- one arch --------------------------------------------------------------
release_arch() {
    local arch="$1"
    local archive="$work_dir/Tempered-${arch}.xcarchive"
    local stage="$work_dir/${arch}"
    local app="$stage/Tempered.app"
    local dmg=""

    step "[${arch}] xcodebuild archive (single arch)"
    rm -rf "$archive" "$stage"
    mkdir -p "$stage"
    local log="$work_dir/archive-${arch}.log"
    if ! xcodebuild archive \
        -project "$PROJECT" \
        -scheme "$SCHEME" \
        -configuration "$CONFIG" \
        -destination 'generic/platform=macOS' \
        -archivePath "$archive" \
        -derivedDataPath "$work_dir/DerivedData" \
        ARCHS="$arch" \
        ONLY_ACTIVE_ARCH=NO \
        CODE_SIGN_STYLE=Manual \
        CODE_SIGN_IDENTITY="$identity" \
        DEVELOPMENT_TEAM="${TEAM_FALLBACK}" \
        ENABLE_HARDENED_RUNTIME=YES \
        >"$log" 2>&1; then
        printf 'release: xcodebuild archive failed for %s; last 120 log lines:\n' "$arch" >&2
        tail -n 120 "$log" >&2
        die "archive failed for ${arch}"
    fi
    grep -E '^\*\* ARCHIVE' "$log" | sed 's/^/    /'
    [ -d "$archive/Products/Applications/Tempered.app" ] ||
        die "the archive contains no Tempered.app: ${archive}"

    step "[${arch}] extract and Developer-ID sign the .app"
    ditto "$archive/Products/Applications/Tempered.app" "$app" ||
        die "could not copy Tempered.app out of the archive"
    # Re-sign explicitly so the artifact's signature is this script's decision,
    # not whatever the archive step happened to do: hardened runtime, a secure
    # timestamp (notarization requires one), and the minimal entitlement set.
    codesign --force --options runtime --timestamp \
        --entitlements "$ENTITLEMENTS" \
        --sign "$identity" "$app" ||
        die "codesign failed for ${arch}; the artifact is not signable with '${identity}'"

    step "[${arch}] verify the signature before anything talks to Apple"
    "$self_dir/verify-release.sh" --arch "$arch" "$app" ||
        die "verify-release rejected the ${arch} .app"

    local version
    version="$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist" 2>/dev/null)"
    [ -n "$version" ] || die "could not read CFBundleShortVersionString from the ${arch} build"
    dmg="$output/Tempered-${version}-${arch}.dmg"

    if [ "$skip_notarize" -eq 0 ]; then
        step "[${arch}] notarize and staple the .app"
        local zip="$work_dir/Tempered-${version}-${arch}.zip"
        ditto -c -k --keepParent "$app" "$zip" || die "could not zip the ${arch} .app"
        notarize "$zip" || die "notarization of the ${arch} .app failed"
        xcrun stapler staple "$app" || die "could not staple the ${arch} .app"
        rm -f "$zip"
    fi

    step "[${arch}] hdiutil create $(basename "$dmg")"
    local stage_dir="$work_dir/dmg-${arch}"
    mkdir -p "$stage_dir"
    ditto "$app" "$stage_dir/Tempered.app" || die "could not stage the ${arch} .app"
    ln -sfn /Applications "$stage_dir/Applications"
    rm -f "$dmg"
    hdiutil create \
        -volname "Tempered ${version}" \
        -srcfolder "$stage_dir" \
        -ov -format UDZO \
        "$dmg" >"$work_dir/hdiutil-${arch}.log" 2>&1 ||
        { tail -n 40 "$work_dir/hdiutil-${arch}.log" >&2; die "hdiutil create failed for ${arch}"; }
    [ -f "$dmg" ] || die "hdiutil reported success but ${dmg} does not exist"

    step "[${arch}] sign the disk image"
    # A downloaded DMG is what Gatekeeper assesses, so it carries its own
    # Developer ID signature with a secure timestamp. `--options runtime` is a
    # Mach-O signing option and means nothing for a disk image, so it is not
    # passed here; the hardened runtime is asserted on the .app instead.
    codesign --force --timestamp --sign "$identity" "$dmg" ||
        die "codesign failed for ${dmg}"

    if [ "$skip_notarize" -eq 0 ]; then
        step "[${arch}] notarize and staple the disk image"
        notarize "$dmg" || die "notarization of ${dmg} failed"
        xcrun stapler staple "$dmg" || die "could not staple ${dmg}"
    fi

    step "[${arch}] verify the shipped artifacts"
    if [ "$skip_notarize" -eq 0 ]; then
        "$self_dir/verify-release.sh" --require-notarized --arch "$arch" "$app" "$dmg" ||
            die "final verification of the ${arch} artifacts failed"
    else
        "$self_dir/verify-release.sh" --arch "$arch" "$app" "$dmg" ||
            die "final verification of the ${arch} artifacts failed"
    fi

    printf '%s\n' "$dmg" >>"$artifacts_file"
    say "    artifact: ${dmg} ($(du -h "$dmg" | cut -f1))"
}

for arch in "${archs[@]}"; do
    release_arch "$arch"
done

step "Release artifacts"
sed 's/^/    /' "$artifacts_file"
if [ "$skip_notarize" -eq 1 ]; then
    say ""
    say "release: artifacts are Developer ID signed and pass scripts/verify-release.sh,"
    say "release: but --skip-notarize means NO notarization ticket and NO publishable build."
fi
say ""
say "release: PASS"
cat "$artifacts_file"
exit 0
