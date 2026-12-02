#!/usr/bin/env bash
#
# Fail closed when the credentials a signed + notarized Tempered release needs
# are missing. Ticket 24; spec "Public repo hygiene" ("no secrets in-tree — the
# seven Apple signing secrets live only in CI variables").
#
# A Tempered release claims to be Developer-ID signed, notarized and stapled.
# An artifact that is only ad-hoc signed (or signed but unnotarized) must never
# be published under that claim, so the release job refuses to start building at
# all when the credentials are absent:
#
#   * `.github/workflows/release.yml` runs this with no arguments (the CI set)
#     as its first step, before a single file is compiled;
#   * `scripts/release.sh` runs it itself with the smaller local set it needs,
#     so the local path cannot quietly ship an un-notarized build either.
#
# Only variable NAMES are ever printed — never a value — so the output is safe
# in a public CI log.
#
# Usage:
#   scripts/require-release-secrets.sh              # the CI set
#   scripts/require-release-secrets.sh VAR [VAR...]  # an explicit set
#
# Exit status: 0 = every named variable is non-empty, 1 = something is missing,
# 2 = usage error.

set -uo pipefail

# The seven secrets a Developer-ID signed + notarized Tempered release needs.
# They are read from `secrets.*` in the workflow and passed in as environment
# variables; nothing here can read them from a file in the repository, because
# nothing secret is in the repository. See README "Release" for how each one is
# produced.
ci_vars=(
    # signing
    APPLE_CERTIFICATE            # base64 of the Developer ID Application .p12
    APPLE_CERTIFICATE_PASSWORD   # password that .p12 was exported with
    APPLE_SIGNING_IDENTITY       # "Developer ID Application: Name (TEAMID)"
    KEYCHAIN_PASSWORD            # any throwaway password for the temp keychain
    # notarization
    APPLE_API_KEY                # App Store Connect API Key ID
    APPLE_API_ISSUER             # App Store Connect issuer UUID
    APPLE_API_KEY_CONTENT        # contents of AuthKey_<KeyID>.p8
)

if [ "$#" -gt 0 ]; then
    vars=("$@")
else
    vars=("${ci_vars[@]}")
fi

if [ "${#vars[@]}" -eq 0 ]; then
    echo "require-release-secrets: no variables requested" >&2
    exit 2
fi

missing=()
for name in "${vars[@]}"; do
    # Reject anything that is not exactly an environment variable name, BEFORE
    # any indirect expansion. The check must match the WHOLE argument: a `case`
    # glob is a prefix match, so `[A-Za-z_][A-Za-z0-9_]*` also accepts
    # "NAME; echo pwned" — and `${!name}` on such a name is an expansion error
    # in bash 5 (it silently yields empty in bash 3.2), which would abandon the
    # loop iteration and report "all N present" while exiting 0: failing OPEN.
    case "$name" in
        '' | [0-9]* | *[!A-Za-z0-9_]*)
            echo "require-release-secrets: '${name}' is not an environment variable name" >&2
            exit 2
            ;;
    esac
    if [ -z "${!name:-}" ]; then
        missing+=("$name")
    fi
done

if [ "${#missing[@]}" -gt 0 ]; then
    printf 'error: release signing/notarization credentials are missing: %s\n' "${missing[*]}" >&2
    cat >&2 <<'EOF'

Tempered publishes only macOS builds that are Developer-ID signed, notarized
and stapled. An ad-hoc signed or unnotarized build is never uploaded, because
the README and SECURITY.md promise a notarized artifact.

  * In CI, set the seven repository secrets named above
    (Settings -> Secrets and variables -> Actions) — see README "Release".
  * Locally, export APPLE_SIGNING_IDENTITY and (for notarization) APPLE_API_KEY,
    APPLE_API_ISSUER and APPLE_API_KEY_PATH, and install a "Developer ID
    Application" certificate in your login keychain. Build the artifacts
    without Apple's service with `scripts/release.sh --skip-notarize`, which
    produces artifacts that are signed but deliberately NOT publishable.

Then re-run the release.
EOF
    exit 1
fi

printf 'release signing/notarization credentials: all %d present\n' "${#vars[@]}"
exit 0
