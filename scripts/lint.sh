#!/usr/bin/env bash
# LINT: source guards that must run as a shell, not inside the test bundle.
#
# Why these live here and not in TemperedTests:
#
# The unit-test bundle is app-hosted (project.yml: TEST_HOST is Tempered.app), so
# every file an XCTest reads is read *by the app*, under the app's bundle
# identifier and its TCC identity. A test that scanned a file in the checkout at
# run time therefore made Tempered.app ask for "files in your Documents folder"
# (~/Documents, where this repository usually sits) on every `xcodebuild test` —
# a prompt loop with nothing to do with anything the app does.
#
# A grep in this script runs as the developer's shell, not as the app, so it
# needs no folder consent, and it still fails the gate on a violation. That is
# strictly stronger than the assertion it replaced: an in-test assertion only
# fails a test run, this fails the gate before the build.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

failures=0

fail() {
    echo "lint: FAIL: $*" >&2
    failures=$((failures + 1))
}

# ---------------------------------------------------------------------------
# 1. The Frame codec (spec seam 1) is bytes in, bytes out.
# ---------------------------------------------------------------------------
# FrameCodec.swift must import nothing at all: no CoreBluetooth, no IOKit, no
# Network, no Foundation, no AppKit/SwiftUI. Transport policy (MTU chunking, GATT
# indication confirmation, request correlation) belongs to the layers above it,
# and a codec that cannot name a framework cannot grow one of those concerns by
# accident. Payload bytes are opaque; whether they parse as protobuf is the RPC
# layer's question.
CODEC="$REPO_ROOT/Sources/Tempered/Transport/FrameCodec.swift"
if [[ ! -f "$CODEC" ]]; then
    fail "expected the Frame codec at ${CODEC#"$REPO_ROOT"/}"
else
    while IFS= read -r violation; do
        [[ -z "$violation" ]] && continue
        fail "Sources/Tempered/Transport/FrameCodec.swift must not import anything (found: ${violation#*:}) — the Frame codec is a byte envelope, and transport/framework policy lives above it (spec seam 1)"
    done < <(grep -nE '^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]' "$CODEC" || true)
fi

# ---------------------------------------------------------------------------
# 2. No test reads the checkout at run time.
# ---------------------------------------------------------------------------
# See the header: such a read is made by the app-hosted test host, which trips
# the ~/Documents TCC prompt. Tests may read the *built product* through
# `Bundle.main` (that lives in DerivedData, outside any protected folder) and
# nothing else.
#
# The patterns are the ways a test can reach the filesystem or its own source
# location from inside a bundle. Comment lines are ignored so this rule can be
# explained in a test file without tripping itself.
TEST_READ_PATTERNS='#filePath|#fileID|#file\b|FileManager|URL\(fileURLWithPath|URL\(filePath|String\(contentsOf:|Data\(contentsOf:|contentsOfFile'
while IFS= read -r violation; do
    [[ -z "$violation" ]] && continue
    fail "test target reads the checkout at run time (the app-hosted test host would trip the Documents-folder TCC prompt): $violation"
done < <(grep -rnE "$TEST_READ_PATTERNS" "$REPO_ROOT/Tests" \
    | grep -vE ':[0-9]+:[[:space:]]*//' || true)

# ---------------------------------------------------------------------------
# 3. The critical flows are still there, under the names and numbers they are documented by.
#    (Five when the gate was written; v2's join them as their tickets land — the
#    exit editor under ticket 06, the Key Selector under ticket 09, settings under
#    ticket 08, Profiles under ticket 13 — and the map is the count.)
# ---------------------------------------------------------------------------
# `Tests/TemperedUITests/CriticalFlows.swift` is the definition of done in code:
# every flow, each naming the one XCUITest that proves it. A map that can rot is
# worse than no map, so every entry is resolved here against the test file it names —
# a renamed or deleted test fails the gate instead of leaving a green suite that no
# longer covers the flow — and the numbers are checked for uniqueness, because two
# flows sharing one slot still resolve while the list stops matching the ticket. It is
# a grep for the same reason as the rules above: no test bundle reads the checkout at
# run time.
FLOWS="$REPO_ROOT/Tests/TemperedUITests/CriticalFlows.swift"
if [[ ! -f "$FLOWS" ]]; then
    fail "expected ticket 23's critical-flow map at ${FLOWS#"$REPO_ROOT"/}"
else
    while IFS= read -r entry; do
        [[ -z "$entry" ]] && continue
        class="${entry%%/*}"
        method="${entry#*/}"
        file="$REPO_ROOT/Tests/TemperedUITests/$class.swift"
        if [[ ! -f "$file" ]]; then
            fail "critical flow $entry: Tests/TemperedUITests/$class.swift does not exist"
        elif ! grep -qE "^[[:space:]]*func[[:space:]]+$method\\(" "$file"; then
            fail "critical flow $entry: $class.swift has no test method named $method (Tests/TemperedUITests/CriticalFlows.swift must name a test that exists)"
        fi
    done < <(grep -oE '"[A-Za-z][A-Za-z0-9]*UITests/[A-Za-z0-9_]+"' "$FLOWS" | tr -d '"')

    # …and no two entries may claim the same number. The number is the ticket's own slot in
    # the spec's seam list, reserved before its ticket lands so an arriving flow takes its own
    # slot and renumbers nothing (settings is 8 and Profiles 9 for that reason). A duplicated
    # number still resolves — both entries name real tests — so the stage above would stay
    # green while "which flow is 6?" acquired two answers and a reader could no longer match
    # this list to the ticket checklist. Numbers are read as text for the same reason as the
    # test names: the gate must not build a test bundle to answer a question about source.
    numbers=$(grep -oE 'number:[[:space:]]*[0-9]+' "$FLOWS" | grep -oE '[0-9]+' || true)
    duplicates=$(printf '%s\n' "$numbers" | sort | uniq -d)
    while IFS= read -r number; do
        [[ -z "$number" ]] && continue
        fail "critical flow $number is claimed by more than one entry in Tests/TemperedUITests/CriticalFlows.swift — each flow takes its own slot in the ticket's list, so a duplicate leaves two answers to \"which flow is $number?\""
    done <<< "$duplicates"
fi

# ---------------------------------------------------------------------------
# 4. The Key Selector's drawn keyboard is authored data, not a generated artefact.
# ---------------------------------------------------------------------------
# The spec says this twice, so it is a gate rather than a code-comment nit: the
# Keyboard view's geometry is hand-authored *data* for the selector, and it must
# never be presented as firmware-derived. `Sources/Tempered/Device/Generated` and the
# device's Physical Layout are the firmware's own geometry; a drawn keycode board that
# read them would be a generated artefact wearing a hand-authored comment, and one
# that lost the comment would leave a reader guessing which of the two geometries is
# the keyboard's.
#
# Two halves, both greps for the same reason as the rules above: the provenance note
# has to exist, and no *code* line may reach a firmware layout (comment lines are
# ignored, because the note itself names what it is not).
DRAWN_LAYOUT="$REPO_ROOT/Sources/Tempered/Picker/KeySelectorKeyboardLayout.swift"
if [[ ! -f "$DRAWN_LAYOUT" ]]; then
    fail "expected the Key Selector's drawn-keyboard layout at ${DRAWN_LAYOUT#"$REPO_ROOT"/}"
else
    for phrase in "hand-authored" "not generated" "never presented as firmware-derived"; do
        if ! grep -qF "$phrase" "$DRAWN_LAYOUT"; then
            fail "Sources/Tempered/Picker/KeySelectorKeyboardLayout.swift does not record its provenance (missing \"$phrase\") — the drawn keyboard is hand-authored data for the selector, never presented as firmware-derived (spec: generated-artefact discipline)"
        fi
    done

    # Comment lines are skipped rather than filtered by a `//` column pattern: the note
    # itself names the layouts it is *not*, and awk can tell a comment from a code line
    # in one place. A code line naming any of them is the violation.
    while IFS= read -r violation; do
        [[ -z "$violation" ]] && continue
        fail "Sources/Tempered/Picker/KeySelectorKeyboardLayout.swift reads a firmware layout (line ${violation%%:*}) — the drawn keyboard's geometry is authored data, not a generated artefact (spec: generated-artefact discipline)"
    done < <(awk '
        /TemperLayout|PhysicalLayout|KeycapGeometry|keycapGeometry|Bundle\.main/ \
        && $0 !~ /^[[:space:]]*(\/\/|\/\*|\*)/ { print FNR ": " $0 }
    ' "$DRAWN_LAYOUT" || true)
fi

# ---------------------------------------------------------------------------
# 5. A test class cannot declare the same test method name twice.
# ---------------------------------------------------------------------------
# Swift accepts a duplicated `func test…` name in one class as an async/throws
# overload and emits no warning. XCTest keys a class's children by test name, so the
# result tree reports fewer children than the class declares and the pair shares one
# identifier: only one of the two methods is addressable by name, and a name-based
# selection or a results scan never runs the other, even though it executed. v2 ticket
# 04 shipped a link-death case exactly that way — 19 declared methods, 18 children,
# and the entry carrying the shared name was the 0.4 ms pure case, with the scripted
# witness reachable by nothing. Grep cannot see this — it is a fact about one class
# body — so each file is walked with awk, tracking which class it is in, and the
# second declaration of a name in the same class is a violation. `extension` blocks
# are followed when they extend a class from the same file, so a test declared that
# way is still checked.
duplicate_test_names() {
    while IFS= read -r -d '' file; do
        awk '
            /^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*(public[[:space:]]+|private[[:space:]]+|internal[[:space:]]+|fileprivate[[:space:]]+|open[[:space:]]+|final[[:space:]]+)*class[[:space:]]+[A-Za-z_][A-Za-z0-9_]*/ {
                for (token = 1; token <= NF; token++) {
                    if ($token == "class") {
                        testClass = $(token + 1)
                        sub(/[:<].*$/, "", testClass)
                        seen[testClass] = 1
                        next
                    }
                }
            }
            /^[[:space:]]*(public[[:space:]]+|private[[:space:]]+|internal[[:space:]]+|fileprivate[[:space:]]+)*extension[[:space:]]+[A-Za-z_]/ {
                for (token = 1; token <= NF; token++) {
                    if ($token == "extension") {
                        name = $(token + 1)
                        sub(/[:<].*$/, "", name)
                        testClass = (name in seen) ? name : ""
                        next
                    }
                }
            }
            /^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*func[[:space:]]+test/ {
                if (testClass == "") { next }
                method = $0
                sub(/^.*func[[:space:]]+/, "", method)
                sub(/[^A-Za-z0-9_].*$/, "", method)
                key = testClass SUBSEP method
                if (key in firstLine) {
                    printf "%s\t%s\t%s\t%d\t%d\n", FILENAME, testClass, method, firstLine[key], FNR
                } else {
                    firstLine[key] = FNR
                }
            }
        ' "$file"
    done < <(find "$REPO_ROOT/Tests" -name '*.swift' -print0)
}

while IFS=$'\t' read -r file testClass method firstLine secondLine; do
    [[ -z "$file" ]] && continue
    fail "${file#"$REPO_ROOT"/}: $testClass declares func $method twice (lines $firstLine and $secondLine) — Swift accepts the pair as an async/throws overload with no warning, and XCTest keys a class's children by test name, so the two share one identifier and only one is ever selected or reported; give each test its own name"
done < <(duplicate_test_names)

# 6. The Keyboard Test never seizes a device, and its decisions never see IOKit.
# ---------------------------------------------------------------------------
# Ticket 16's two hard rules, as greps rather than as memories.
#
# `kIOHIDOptionsTypeSeizeDevice` is the one flag that would let Tempered take a
# keyboard from the person using it; ADR 0004 settles that it must not exist. A
# surfaced grep is what makes "observer only" true after the next refactor, not just
# today: the flag cannot be added without deleting this rule first.
while IFS= read -r violation; do
    [[ -z "$violation" ]] && continue
    fail "the Keyboard Test must never seize a device (ADR 0004: observer only): $violation"
# Comment lines are ignored so the rule can be explained where it matters — the rule
# bans the flag in code, and every mention of it in the tree today is prose saying why
# it is absent.
done < <(grep -rn "kIOHIDOptionsTypeSeizeDevice" "$REPO_ROOT/Sources" \
    | grep -vE ':[0-9]+:[[:space:]]*//' || true)

# The decision layer is pure: every verdict the key test renders (consent, scoping,
# capture, glow, inferred layer, unobservable bindings) is a value a unit test drives
# with the IOKit driver absent. A decision file that imported IOKit or IOKit.hid could
# not be tested that way, so the imports are refused here rather than discovered in a
# review. The driver itself — `IOKitHIDObserver` — is the one file allowed to import
# them, and it decides nothing.
PURE_KEYTEST_FILES=(
    "Sources/Tempered/KeyTest/KeyTestUsage.swift"
    "Sources/Tempered/KeyTest/KeyTestBindingIndex.swift"
    "Sources/Tempered/KeyTest/KeyTestGlow.swift"
    "Sources/Tempered/KeyTest/KeyTestUnobservable.swift"
    "Sources/Tempered/KeyTest/KeyTestLayerInference.swift"
    "Sources/Tempered/KeyTest/KeyTestCapture.swift"
    "Sources/Tempered/KeyTest/KeyTestCaptureMode.swift"
    "Sources/Tempered/KeyTest/KeyboardEventTap.swift"
    "Sources/Tempered/KeyTest/KeyTestScope.swift"
    "Sources/Tempered/KeyTest/KeyTestState.swift"
    "Sources/Tempered/KeyTest/KeyTestPresentation.swift"
    "Sources/Tempered/KeyTest/InputMonitoringConsent.swift"
    "Sources/Tempered/KeyTest/AccessibilityConsent.swift"
    "Sources/Tempered/KeyTest/PermissionConsentCopy.swift"
    "Sources/Tempered/KeyTest/AccessibilityAccessChecking.swift"
    "Sources/Tempered/KeyTest/HIDObservation.swift"
)
for file in "${PURE_KEYTEST_FILES[@]}"; do
    path="$REPO_ROOT/$file"
    if [[ ! -f "$path" ]]; then
        fail "expected the key-test decision file at $file"
        continue
    fi
    while IFS= read -r violation; do
        [[ -z "$violation" ]] && continue
        fail "$file must import no IOKit, AppKit, CoreBluetooth, CoreGraphics or ApplicationServices — the decisions are tested with the HID driver and the event tap absent (found: ${violation#*:})"
    done < <(grep -nE '^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+(IOKit|IOKit\.hid|AppKit|CoreBluetooth|CoreGraphics|ApplicationServices|Carbon)' "$path" || true)
done

# ---------------------------------------------------------------------------
# 7. Exactly one production file creates a keyboard event tap.
# ---------------------------------------------------------------------------
# Ticket 02's capture mode is a modifying `CGEventTap`. Ticket 02's seam is the
# injectable driver, so the platform call lives in one file the decisions never see
# (`CoreGraphicsEventTap`), exactly as `IOKitHIDObserver` is the only file importing
# IOKit. A second creation site is how "capture only while the test is open" becomes
# false: two taps, one of them nobody stops on close. The grep is the same style as
# the seize rule above, and it also fails if the allowed file loses the call — the
# guard must not pass because the feature was deleted by accident.
TAP_CREATION_PATTERN='CGEvent\.tapCreate|CGEventTapCreate'
TAP_DRIVER="$REPO_ROOT/Sources/Tempered/KeyTest/CoreGraphicsEventTap.swift"
if [[ ! -f "$TAP_DRIVER" ]]; then
    fail "expected the Keyboard Test's event-tap driver at ${TAP_DRIVER#"$REPO_ROOT"/} — capture has one platform file, and it is missing"
elif ! grep -qE "$TAP_CREATION_PATTERN" "$TAP_DRIVER"; then
    fail "${TAP_DRIVER#"$REPO_ROOT"/} no longer creates an event tap — the guard cannot pass vacuously, so either restore capture or delete this rule with the feature"
fi
while IFS= read -r violation; do
    [[ -z "$violation" ]] && continue
    file="${violation%%:*}"
    [[ "$file" == "$TAP_DRIVER" ]] && continue
    fail "only Sources/Tempered/KeyTest/CoreGraphicsEventTap.swift may create a keyboard event tap (found in ${file#"$REPO_ROOT"/}) — a second tap is one nobody stops when the test closes (ADR 0007)"
done < <(grep -rnE "$TAP_CREATION_PATTERN" "$REPO_ROOT/Sources" || true)

# ---------------------------------------------------------------------------
# 8. A sidebar section's prose lives behind its ⓘ, not in the list.
# ---------------------------------------------------------------------------
# The owner's layout note: under **Profiles**, two paragraphs of explanation sat in the
# sidebar and ate the rows' room. They moved verbatim into the section's ⓘ
# (`EditorSidebarSection.info`, drawn by `SidebarSectionHeader`), and the rule that keeps
# them there is this one — the copy has to be *in* the section's info value, and it may not
# be drawn back into the section's list. Neither half can be checked by a test: the first
# is a fact about which source file names the constant, and the second about a file's body,
# and a test bundle that read either would read the checkout at run time (rule 2).
#
# Comment lines are skipped so the copies can be *named* in a doc comment where the reason
# they are not drawn is explained.
SIDEBAR_INFO="Sources/Tempered/Shell/EditorSidebar.swift"
SIDEBAR_LIST="Sources/Tempered/UI/ProfilesSectionView.swift"
for constant in ProfileSectionCopy.emptyDetail ProfileSectionCopy.importNote; do
    if [[ -f "$REPO_ROOT/$SIDEBAR_INFO" ]] && ! grep -qF "$constant" "$REPO_ROOT/$SIDEBAR_INFO"; then
        fail "$SIDEBAR_INFO does not carry $constant — a section's prose belongs in its ⓘ value (EditorSidebarSection.info), which is where the words and the header that draws them are kept together"
    fi
    while IFS= read -r violation; do
        [[ -z "$violation" ]] && continue
        fail "$SIDEBAR_LIST draws $constant in the list (line ${violation%%:*}) — the section's prose belongs behind the ⓘ in its heading, so the list is rows; see EditorSidebarSection.info"
    done < <(awk -v constant="$constant" 'index($0, constant) && $0 !~ /^[[:space:]]*(\/\/|\/\*|\*)/ { print FNR }' "$REPO_ROOT/$SIDEBAR_LIST" 2>/dev/null || true)
done

if (( failures > 0 )); then
    echo "lint: $failures violation(s)" >&2
    exit 1
fi

echo "==> lint passed: Frame codec imports nothing, no test reads the checkout, the critical flows resolve and hold distinct numbers, the drawn keyboard is authored data, no test name is declared twice in a class, the Keyboard Test never seizes, its decisions import no platform framework, exactly one file creates the event tap, and a sidebar section's prose lives behind its ⓘ"
