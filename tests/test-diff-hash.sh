#!/usr/bin/env bash
# Tests for hooks/diff-hash.sh.

set -uo pipefail
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/helpers.sh
source "$SELF_DIR/lib/helpers.sh"

echo "-- diff-hash.sh --"

test_case "exits non-zero outside a git repo"
dir="$(mktempd)"
out="$("$DIFF_HASH_BIN" "$dir" 2>&1)"; code=$?
assert_exit 1 "$code" "exit code"

test_case "emits a hash for a clean repo (no diff)"
dir="$(mktempd)"; init_repo "$dir"
out="$("$DIFF_HASH_BIN" "$dir")"
[ -n "$out" ] && pass || fail "hash was empty"

test_case "is deterministic for the same diff"
dir="$(mktempd)"; init_repo "$dir"
add_code_change "$dir" "foo.py" "print('hi')"
h1="$("$DIFF_HASH_BIN" "$dir")"
h2="$("$DIFF_HASH_BIN" "$dir")"
assert_eq "$h1" "$h2" "determinism"

test_case "changes when tracked content changes"
dir="$(mktempd)"; init_repo "$dir"
add_code_change "$dir" "foo.py" "print('hi')"
h1="$("$DIFF_HASH_BIN" "$dir")"
add_code_change "$dir" "foo.py" "print('bye')"
h2="$("$DIFF_HASH_BIN" "$dir")"
assert_ne "$h1" "$h2" "hash changes with content"

test_case "changes when an untracked file is added"
dir="$(mktempd)"; init_repo "$dir"
h1="$("$DIFF_HASH_BIN" "$dir")"
add_code_change "$dir" "new.py" "print('new')"
h2="$("$DIFF_HASH_BIN" "$dir")"
assert_ne "$h1" "$h2" "hash changes with untracked file"

test_case "defaults to current directory when no arg is given"
dir="$(mktempd)"; init_repo "$dir"
h_arg="$("$DIFF_HASH_BIN" "$dir")"
h_pwd="$(cd "$dir" && "$DIFF_HASH_BIN")"
assert_eq "$h_arg" "$h_pwd" "default path matches explicit path"

# Regression: untracked non-code artifacts (test reports, log files, build
# output) used to enter the hash and invalidate the blessing on every Stop.
test_case "ignores untracked non-code artifacts (coverage, logs, htmlcov)"
dir="$(mktempd)"; init_repo "$dir"
add_code_change "$dir" "foo.py" "print('hi')"
h1="$("$DIFF_HASH_BIN" "$dir")"
mkdir -p "$dir/coverage" "$dir/htmlcov" "$dir/.pytest_cache"
printf 'html report\n'  > "$dir/coverage/index.html"
printf 'junit\n'        > "$dir/coverage.xml"
printf 'log noise\n'    > "$dir/test.log"
printf 'cache marker\n' > "$dir/.pytest_cache/CACHEDIR.TAG"
printf 'binary\n'       > "$dir/.coverage"
h2="$("$DIFF_HASH_BIN" "$dir")"
assert_eq "$h1" "$h2" "untracked non-code does not affect hash"

test_case "ignores tracked non-code edits (README, package.json, configs)"
dir="$(mktempd)"; init_repo "$dir"
add_code_change "$dir" "foo.py" "print('hi')"
h1="$("$DIFF_HASH_BIN" "$dir")"
printf 'changelog\n' >> "$dir/README.md"
printf '{"name":"x"}\n' > "$dir/package.json"
h2="$("$DIFF_HASH_BIN" "$dir")"
assert_eq "$h1" "$h2" "tracked non-code edits do not affect hash"

test_case "still changes when a code file is edited alongside non-code"
dir="$(mktempd)"; init_repo "$dir"
add_code_change "$dir" "foo.py" "print('hi')"
h1="$("$DIFF_HASH_BIN" "$dir")"
add_code_change "$dir" "foo.py" "print('different')"
printf 'irrelevant\n' >> "$dir/README.md"
h2="$("$DIFF_HASH_BIN" "$dir")"
assert_ne "$h1" "$h2" "code change still changes hash"

report
