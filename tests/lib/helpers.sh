#!/usr/bin/env bash
# Shared test helpers. Sourced by each test-*.sh file.

set -uo pipefail

TESTS_PASSED=0
TESTS_FAILED=0
CURRENT_TEST=""

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOOK_BIN="$REPO_ROOT/hooks/prod-gate.sh"
DIFF_HASH_BIN="$REPO_ROOT/hooks/diff-hash.sh"
INSTALL_BIN="$REPO_ROOT/install.sh"
UNINSTALL_BIN="$REPO_ROOT/uninstall.sh"

# test NAME        — start a new test case.
test_case() {
    CURRENT_TEST="$1"
}

# pass             — record a success for the current test.
pass() {
    TESTS_PASSED=$((TESTS_PASSED + 1))
    printf '  \033[32mPASS\033[0m  %s\n' "$CURRENT_TEST"
}

# fail MESSAGE     — record a failure and print the message.
fail() {
    TESTS_FAILED=$((TESTS_FAILED + 1))
    printf '  \033[31mFAIL\033[0m  %s\n        %s\n' "$CURRENT_TEST" "$1"
}

# assert_eq EXPECTED ACTUAL [CONTEXT]
assert_eq() {
    if [ "$1" = "$2" ]; then
        pass
    else
        fail "${3:-assert_eq} expected='$1' actual='$2'"
    fi
}

# assert_ne NOT_EXPECTED ACTUAL [CONTEXT]
assert_ne() {
    if [ "$1" != "$2" ]; then
        pass
    else
        fail "${3:-assert_ne} both='$1'"
    fi
}

# assert_contains HAYSTACK NEEDLE [CONTEXT]
assert_contains() {
    case "$1" in
        *"$2"*) pass ;;
        *) fail "${3:-assert_contains} haystack did not contain '$2'" ;;
    esac
}

# assert_not_contains HAYSTACK NEEDLE [CONTEXT]
assert_not_contains() {
    case "$1" in
        *"$2"*) fail "${3:-assert_not_contains} haystack contained '$2'" ;;
        *) pass ;;
    esac
}

# assert_exit CODE ACTUAL [CONTEXT]
assert_exit() {
    assert_eq "$1" "$2" "${3:-exit code}"
}

# mktempd          — create an auto-cleaned temp directory, echo its path.
mktempd() {
    local d
    d="$(mktemp -d -t prod-gates-test.XXXXXX)"
    TEMP_DIRS+=("$d")
    printf '%s' "$d"
}

# cleanup_temps    — remove all directories created by mktempd.
cleanup_temps() {
    local d
    for d in "${TEMP_DIRS[@]:-}"; do
        [ -n "$d" ] && [ -d "$d" ] && rm -rf "$d"
    done
}

TEMP_DIRS=()
trap cleanup_temps EXIT

# init_repo DIR    — create a git repo at DIR with one initial commit.
init_repo() {
    local dir="$1"
    (
        cd "$dir"
        git init -q -b main
        git config user.email "test@prod-gates.local"
        git config user.name  "prod-gates test"
        printf 'initial\n' > README.md
        git add README.md
        git commit -q -m "init"
    )
}

# add_code_change DIR FILE CONTENT — write FILE with CONTENT in DIR and leave it uncommitted.
add_code_change() {
    local dir="$1" file="$2" content="$3"
    printf '%s\n' "$content" > "$dir/$file"
}

# write_blessing DIR — compute canonical hash for DIR and write it to the test's blessing file.
write_blessing() {
    local dir="$1" blessing="$2"
    "$DIFF_HASH_BIN" "$dir" > "$blessing"
}

# run_hook DIR BLESSING_FILE — run the Stop hook with CWD=DIR and the given
# blessing file path. Stores results in LAST_HOOK_EXIT and LAST_HOOK_OUTPUT so
# tests can inspect each independently (avoids trailing-newline stripping).
run_hook() {
    local dir="$1" blessing="$2"
    LAST_HOOK_OUTPUT="$(cd "$dir" && PROD_GATES_BLESSING="$blessing" bash "$HOOK_BIN" <<<'{"stop_hook_active":false}' 2>&1)"
    LAST_HOOK_EXIT=$?
}

LAST_HOOK_EXIT=0
LAST_HOOK_OUTPUT=""

# report — print the pass/fail summary and exit with 0 or 1.
report() {
    printf '\n%d passed, %d failed\n' "$TESTS_PASSED" "$TESTS_FAILED"
    [ "$TESTS_FAILED" = 0 ]
}
