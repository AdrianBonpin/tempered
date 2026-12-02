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

# The one invocation every gate script uses, so no script can drift on scheme,
# configuration, destination, or DerivedData.
XCODEBUILD_ARGS=(
    -project "$PROJECT"
    -scheme "$SCHEME"
    -configuration "$CONFIG"
    -destination "$DESTINATION"
    -derivedDataPath "$DERIVED_DATA"
    TEMPERED_LOCAL_SIGN_IDENTITY="$LOCAL_SIGN_IDENTITY"
)

xcodebuild_run() {
    xcodebuild "${XCODEBUILD_ARGS[@]}" "$@"
}

# ---------------------------------------------------------------------------
# Machine-wide test lock
# ---------------------------------------------------------------------------
# The unit-test bundle is app-hosted, so every worktree builds an app with the
# same bundle identifier (com.adrianbonpin.tempered). Two `xcodebuild test` runs
# at once — two agents in two worktrees — therefore fight over one test host and
# the loser dies with "The test runner hung before establishing connection".
# Neither run is wrong; they simply may not overlap.
#
# So test invocations are serialised with a lock that is machine-wide (one file
# under ~/Library/Caches, not the checkout) and crash-tolerant: it is a
# python3 `fcntl.flock` on an open file, so the kernel releases it when the
# holding process dies, however it dies. There is no stale-lock case to detect
# and no lock directory to clean up, and the lock file itself is never deleted
# (deleting a file that is still locked is what breaks flock's guarantee).
#
# The lock is held for exactly one test invocation: acquired immediately before
# `xcodebuild test`, released when the child exits.
#
# One honest gap: the lock belongs to the wrapper, not to xcodebuild (Python
# makes file descriptors non-inheritable), so a wrapper killed with SIGKILL frees
# the lock even if its `xcodebuild` child survives as an orphan. SIGINT, SIGTERM
# and SIGHUP are forwarded to the child, which covers ^C and a killed agent, and
# the alternative — a lock that can be left stale — would wedge every later run
# on the machine. Freed early only ever recreates the collision this prevents.
#
# `scripts/check.sh` does not take it separately — it runs `scripts/test.sh`,
# which already holds it, and holding it twice from one process tree would
# deadlock the gate.
#   TEMPERED_TEST_LOCK_FILE     where the lock lives (default under ~/Library/Caches)
#   TEMPERED_TEST_LOCK_TIMEOUT  seconds to wait before giving up (default 3600)
TEST_LOCK_FILE="${TEMPERED_TEST_LOCK_FILE:-$HOME/Library/Caches/Tempered/test.lock}"
TEST_LOCK_TIMEOUT="${TEMPERED_TEST_LOCK_TIMEOUT:-3600}"

# The lock holder. Runs the given command with the machine-wide test lock held,
# announcing the wait so a reader knows why a run is slow.
read -r -d '' _TEST_LOCK_PY <<'PY' || true
import errno, fcntl, os, signal, subprocess, sys, time

lock_path, timeout_s, repo = sys.argv[1], float(sys.argv[2]), sys.argv[3]
cmd = sys.argv[4:]
if not cmd:
    sys.exit("error: the test lock needs a command to run")

os.makedirs(os.path.dirname(lock_path), exist_ok=True)
fh = open(lock_path, "a+")


def holder():
    fh.seek(0)
    text = fh.read().strip()
    return text or "an unrecorded test run"


start = time.monotonic()
announced = False
last_note = 0.0
while True:
    try:
        fcntl.flock(fh.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        break
    except OSError as exc:
        if exc.errno not in (errno.EACCES, errno.EAGAIN):
            raise
    waited = time.monotonic() - start
    if waited > timeout_s:
        sys.stderr.write(
            "error: gave up waiting %.0fs for the machine-wide test lock (%s)\n"
            "       held by: %s\n"
            "       raise the wait with TEMPERED_TEST_LOCK_TIMEOUT=<seconds>\n"
            % (waited, lock_path, holder())
        )
        sys.exit(1)
    if not announced:
        announced = True
        last_note = waited
        print(
            "==> waiting for the machine-wide Tempered test lock (%s)" % lock_path,
            flush=True,
        )
        print("    held by: %s" % holder(), flush=True)
        print(
            "    another run is using the app-hosted test host; this one queues "
            "instead of failing",
            flush=True,
        )
    elif waited - last_note >= 30:
        last_note = waited
        print("==> still waiting for the test lock (%.0fs)" % waited, flush=True)
    time.sleep(0.25)

fh.seek(0)
fh.truncate()
fh.write(
    "pid %d in %s since %s\n"
    % (os.getpid(), repo, time.strftime("%Y-%m-%d %H:%M:%S"))
)
fh.flush()
if announced:
    print("==> test lock acquired after %.0fs" % (time.monotonic() - start), flush=True)

child = subprocess.Popen(cmd)


def forward(signum, _frame):
    # A harness that is interrupted should take the test run with it, rather than
    # leaving an orphan xcodebuild that the next run would collide with.
    if child.poll() is None:
        try:
            child.send_signal(signum)
        except OSError:
            pass


for signum in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
    signal.signal(signum, forward)

status = child.wait()

fh.seek(0)
fh.truncate()
fh.flush()
sys.exit(status if status >= 0 else 128 - status)
PY

# with_test_lock CMD...: run CMD holding the machine-wide test lock.
with_test_lock() {
    require_tool python3 python3
    python3 -c "$_TEST_LOCK_PY" "$TEST_LOCK_FILE" "$TEST_LOCK_TIMEOUT" "$REPO_ROOT" "$@"
}

# xcodebuild_test_run ARGS...: `xcodebuild test`, serialised machine-wide.
xcodebuild_test_run() {
    with_test_lock xcodebuild "${XCODEBUILD_ARGS[@]}" "$@"
}
