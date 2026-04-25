#!/usr/bin/env bash
# Integration-style tests for the Stop hook. Each case builds a fresh temp
# git repo, writes `.prod-gates.sh` to stub typecheck / coverage / mutation
# commands, and runs the hook with a test-scoped blessing file.

set -uo pipefail
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/helpers.sh
source "$SELF_DIR/lib/helpers.sh"

# make_project DIR [CONFIG]
#   Initialize a git repo at DIR, add a code change, and optionally write
#   `.prod-gates.sh` with CONFIG (which must define the three *_CMD vars).
make_project() {
    local dir="$1" config="${2:-}"
    init_repo "$dir"
    add_code_change "$dir" "main.py" "x = 1"
    if [ -n "$config" ]; then
        printf '%s\n' "$config" > "$dir/.prod-gates.sh"
    fi
}

BLESSING="$(mktempd)/blessing"

echo "-- Stop hook --"

test_case "no git repo → allow (exit 0, no output)"
dir="$(mktempd)"
run_hook "$dir" "$BLESSING"
assert_exit 0 "$LAST_HOOK_EXIT" "exit"
assert_eq "" "$LAST_HOOK_OUTPUT" "empty stdout"

test_case "git repo with no code changes → allow"
dir="$(mktempd)"; init_repo "$dir"
run_hook "$dir" "$BLESSING"
assert_exit 0 "$LAST_HOOK_EXIT" "exit"
assert_eq "" "$LAST_HOOK_OUTPUT" "empty stdout"

test_case "code change without blessing → block (blessing failure)"
dir="$(mktempd)"; make_project "$dir"
rm -f "$BLESSING"
run_hook "$dir" "$BLESSING"
assert_exit 0 "$LAST_HOOK_EXIT" "exit"
assert_contains "$LAST_HOOK_OUTPUT" '"decision":"block"' "decision=block"
assert_contains "$LAST_HOOK_OUTPUT" 'prod-reviewer subagent has not approved' "blessing message"

test_case "code change with wrong-hash blessing → block"
dir="$(mktempd)"; make_project "$dir"
printf 'not-the-real-hash\n' > "$BLESSING"
run_hook "$dir" "$BLESSING"
assert_contains "$LAST_HOOK_OUTPUT" 'prod-reviewer subagent has not approved' "blessing mismatch"

test_case "correct blessing, no manifest, no config → block with manifest message"
dir="$(mktempd)"; make_project "$dir"
write_blessing "$dir" "$BLESSING"
run_hook "$dir" "$BLESSING"
assert_not_contains "$LAST_HOOK_OUTPUT" 'prod-reviewer subagent has not approved' "no blessing error"
assert_contains "$LAST_HOOK_OUTPUT" 'No recognized project manifest' "manifest error"

test_case "DISABLE_PROD_GATES=1 → allow even with failing state"
dir="$(mktempd)"; make_project "$dir" 'DISABLE_PROD_GATES=1'
run_hook "$dir" "$BLESSING"
assert_exit 0 "$LAST_HOOK_EXIT" "exit"
assert_eq "" "$LAST_HOOK_OUTPUT" "empty stdout"

test_case "custom COVERAGE_CMD succeeds → allow"
dir="$(mktempd)"
make_project "$dir" 'COVERAGE_CMD="true"'
write_blessing "$dir" "$BLESSING"
run_hook "$dir" "$BLESSING"
assert_exit 0 "$LAST_HOOK_EXIT" "exit"
assert_eq "" "$LAST_HOOK_OUTPUT" "empty stdout (all gates passed)"

test_case "custom COVERAGE_CMD fails → block with coverage message"
dir="$(mktempd)"
make_project "$dir" 'COVERAGE_CMD="false"'
write_blessing "$dir" "$BLESSING"
run_hook "$dir" "$BLESSING"
assert_contains "$LAST_HOOK_OUTPUT" 'Tests failed or coverage is below 100%' "coverage fail"

test_case "custom TYPECHECK_CMD fails → block with typecheck message"
dir="$(mktempd)"
make_project "$dir" 'TYPECHECK_CMD="false"
COVERAGE_CMD="true"'
write_blessing "$dir" "$BLESSING"
run_hook "$dir" "$BLESSING"
assert_contains "$LAST_HOOK_OUTPUT" 'Typecheck/build failed' "typecheck fail"

test_case "custom MUTATION_CMD fails → block with mutation message"
dir="$(mktempd)"
make_project "$dir" 'COVERAGE_CMD="true"
MUTATION_CMD="false"'
write_blessing "$dir" "$BLESSING"
run_hook "$dir" "$BLESSING"
assert_contains "$LAST_HOOK_OUTPUT" 'Mutation testing detected surviving mutants' "mutation fail"

test_case "all gates pass with custom commands → allow"
dir="$(mktempd)"
make_project "$dir" 'TYPECHECK_CMD="true"
COVERAGE_CMD="true"
MUTATION_CMD="true"'
write_blessing "$dir" "$BLESSING"
run_hook "$dir" "$BLESSING"
assert_exit 0 "$LAST_HOOK_EXIT" "exit"
assert_eq "" "$LAST_HOOK_OUTPUT" "empty stdout"

test_case "multiple failures accumulate in one block message"
dir="$(mktempd)"
make_project "$dir" 'TYPECHECK_CMD="false"
COVERAGE_CMD="false"
MUTATION_CMD="false"'
write_blessing "$dir" "$BLESSING"
run_hook "$dir" "$BLESSING"
assert_contains "$LAST_HOOK_OUTPUT" 'Typecheck/build failed' "typecheck in combined"
assert_contains "$LAST_HOOK_OUTPUT" 'Tests failed or coverage' "coverage in combined"
assert_contains "$LAST_HOOK_OUTPUT" 'Mutation testing' "mutation in combined"

test_case "non-code diff (docs only) → allow"
dir="$(mktempd)"; init_repo "$dir"
printf 'more docs\n' >> "$dir/README.md"
run_hook "$dir" "$BLESSING"
assert_exit 0 "$LAST_HOOK_EXIT" "exit"
assert_eq "" "$LAST_HOOK_OUTPUT" "empty stdout"

test_case "stdin payload is consumed without error"
dir="$(mktempd)"
# No git repo → allow, even with a long payload. Verifies stdin drain.
out="$(cd "$dir" && printf '{"stop_hook_active":false,"tool_name":"Stop","session_id":"xyz"}' \
    | bash "$HOOK_BIN" 2>&1)"; code=$?
assert_exit 0 "$code" "exit"
assert_eq "" "$out" "drained stdin, emitted nothing"

report
