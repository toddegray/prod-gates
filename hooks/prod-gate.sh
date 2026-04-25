#!/usr/bin/env bash
# Stop hook for Claude Code — blocks turn-completion until the production
# quality gates pass.
#
# Mechanical gates run here:
#   - typecheck / build (catches fabricated packages and symbol fabrication)
#   - 100% test coverage
#   - mutation testing (opt-in: only when configured in the repo)
#
# Judgment gates (shape, simplicity, readability, security) are enforced by
# the prod-reviewer subagent, which writes a diff-bound blessing file when it
# approves. This hook verifies the blessing matches the current diff.
#
# Per-repo overrides: drop a `.prod-gates.sh` file in the repo root to set
# TYPECHECK_CMD, COVERAGE_CMD, MUTATION_CMD, or DISABLE_PROD_GATES=1.
# It is sourced after auto-detection, so explicit settings win.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DIFF_HASH_BIN="$SCRIPT_DIR/diff-hash.sh"
BLESSING_FILE="${PROD_GATES_BLESSING:-/tmp/claude-prod-blessing}"

# -------- helpers --------

# Emit a JSON Stop-hook decision that blocks the turn and shows the reason.
block() {
    local reason="$1"
    reason="${reason//\\/\\\\}"
    reason="${reason//\"/\\\"}"
    reason="${reason//$'\n'/\\n}"
    printf '{"decision":"block","reason":"%s"}\n' "$reason"
    exit 0
}

allow() { exit 0; }

# Run a command, redirect combined output to a log file, return its exit code.
run_logged() {
    local cmd="$1" log="$2"
    bash -c "$cmd" >"$log" 2>&1
}

# Inspect a coverage report log for an "All files" / total row and confirm
# every numeric column is 100. Returns 0 if 100%, 1 if below, 2 if no row found.
parse_coverage_table() {
    awk '
        BEGIN { found = 0 }
        /^[[:space:]]*All files/ || /^total:/ {
            found = 1
            line = $0
            # Strip ANSI color codes.
            gsub(/\x1b\[[0-9;]*m/, "", line)
            # Split on either pipe (jest/vitest/bun) or whitespace (go tool cover).
            n = split(line, parts, /[|]/)
            if (n < 2) {
                # go tool cover output: "total:                    (statements)         100.0%"
                # Use POSIX-portable match (no third-arg array; macOS BSD awk).
                if (match(line, /[0-9]+\.?[0-9]*%/) > 0) {
                    pct = substr(line, RSTART, RLENGTH - 1) + 0
                    if (pct < 100) { exit 1 } else { exit 0 }
                }
                exit 2
            }
            for (i = 2; i <= n; i++) {
                cell = parts[i]
                gsub(/[[:space:]]/, "", cell)
                if (cell == "" || cell ~ /^-+$/) continue
                if (cell ~ /^[0-9]+(\.[0-9]+)?$/) {
                    if (cell + 0 < 100) { exit 1 }
                }
            }
            exit 0
        }
        END { if (!found) exit 2 }
    ' "$1"
}

# -------- read hook payload --------

# Drain stdin so callers don't get SIGPIPE. The payload itself is unused —
# the gates are deterministic, so we re-run them on every Stop attempt rather
# than short-circuiting on stop_hook_active (which would let Claude bypass a
# failed gate just by trying to stop a second time).
cat >/dev/null

CWD="$(pwd)"

# -------- per-repo override --------

DISABLE_PROD_GATES=0
TYPECHECK_CMD=""
COVERAGE_CMD=""
MUTATION_CMD=""
if [ -f "$CWD/.prod-gates.sh" ]; then
    # shellcheck disable=SC1091
    source "$CWD/.prod-gates.sh"
fi
if [ "${DISABLE_PROD_GATES:-0}" = "1" ]; then
    allow
fi

# -------- gate 0: anything to gate? --------

if ! git -C "$CWD" rev-parse --git-dir >/dev/null 2>&1; then
    # Not a git repo — we have no reliable diff. Allow, since most config and
    # documentation work happens outside git anyway.
    allow
fi

CODE_RE='\.(ts|tsx|js|jsx|mjs|cjs|py|go|rs|rb|java|kt|swift|c|cc|cpp|h|hpp|m|mm|cs|php|lua|sh|bash)$'
TRACKED_CHANGED="$(git -C "$CWD" diff HEAD --name-only 2>/dev/null | grep -E "$CODE_RE" || true)"
UNTRACKED="$(git -C "$CWD" ls-files --others --exclude-standard 2>/dev/null | grep -E "$CODE_RE" || true)"
if [ -z "$TRACKED_CHANGED" ] && [ -z "$UNTRACKED" ]; then
    allow
fi

# -------- judgment gates: blessing match --------

FAILURES=""

CURRENT_HASH="$("$DIFF_HASH_BIN" "$CWD" 2>/dev/null || true)"
BLESSED_HASH=""
if [ -f "$BLESSING_FILE" ]; then
    BLESSED_HASH="$(cat "$BLESSING_FILE" 2>/dev/null || true)"
fi
if [ -z "$CURRENT_HASH" ] || [ "$BLESSED_HASH" != "$CURRENT_HASH" ]; then
    FAILURES+=$'\n- The prod-reviewer subagent has not approved the current diff. Invoke the `prod-reviewer` subagent via the Agent tool to review shape, simplicity, readability, and security. The agent writes the blessing file when (and only when) all four gates pass.'
fi

# -------- typecheck / build --------

TYPECHECK_LOG="/tmp/claude-prod-gate-typecheck.log"
: > "$TYPECHECK_LOG"

if [ -z "$TYPECHECK_CMD" ]; then
    if [ -f "$CWD/tsconfig.json" ]; then
        if [ -f "$CWD/package.json" ] && grep -q '"typecheck"' "$CWD/package.json"; then
            if [ -f "$CWD/bun.lockb" ] || [ -f "$CWD/bun.lock" ]; then
                TYPECHECK_CMD="bun run typecheck"
            else
                TYPECHECK_CMD="npm run typecheck --silent"
            fi
        elif [ -f "$CWD/bun.lockb" ] || [ -f "$CWD/bun.lock" ]; then
            TYPECHECK_CMD="bunx tsc --noEmit"
        else
            TYPECHECK_CMD="npx --no-install tsc --noEmit"
        fi
    elif [ -f "$CWD/go.mod" ]; then
        TYPECHECK_CMD="go build ./..."
    elif [ -f "$CWD/Cargo.toml" ]; then
        TYPECHECK_CMD="cargo check --all-targets --quiet"
    elif [ -f "$CWD/pyproject.toml" ] && grep -qE '(pyright|mypy)' "$CWD/pyproject.toml" 2>/dev/null; then
        if grep -q 'pyright' "$CWD/pyproject.toml"; then
            TYPECHECK_CMD="pyright"
        else
            TYPECHECK_CMD="mypy ."
        fi
    fi
fi

if [ -n "$TYPECHECK_CMD" ]; then
    if ! run_logged "$TYPECHECK_CMD" "$TYPECHECK_LOG"; then
        FAILURES+=$'\n- Typecheck/build failed (`'"$TYPECHECK_CMD"$'`) — see '"$TYPECHECK_LOG"$'. Fabricated packages, missing exports, and wrong call signatures all surface here.'
    fi
fi

# -------- coverage --------

COVERAGE_LOG="/tmp/claude-prod-gate-coverage.log"
: > "$COVERAGE_LOG"

PARSE_COVERAGE=0  # 1 = use parse_coverage_table after run; 0 = trust exit code

if [ -z "$COVERAGE_CMD" ]; then
    if [ -f "$CWD/bun.lockb" ] || [ -f "$CWD/bun.lock" ]; then
        COVERAGE_CMD="bun test --coverage"
        PARSE_COVERAGE=1
    elif [ -f "$CWD/package.json" ]; then
        COVERAGE_CMD="npm test --silent -- --coverage"
        PARSE_COVERAGE=1
    elif [ -f "$CWD/pyproject.toml" ] || [ -f "$CWD/setup.py" ] || [ -f "$CWD/setup.cfg" ]; then
        COVERAGE_CMD="pytest --cov --cov-report=term --cov-fail-under=100"
    elif [ -f "$CWD/go.mod" ]; then
        COVERAGE_CMD="go test -coverprofile=/tmp/claude-prod-gate-cover.out ./... && go tool cover -func=/tmp/claude-prod-gate-cover.out"
        PARSE_COVERAGE=1
    elif [ -f "$CWD/Cargo.toml" ]; then
        if command -v cargo-tarpaulin >/dev/null 2>&1; then
            COVERAGE_CMD="cargo tarpaulin --fail-under 100 --skip-clean"
        else
            FAILURES+=$'\n- cargo-tarpaulin is not installed; install it so 100% coverage can be enforced (`cargo install cargo-tarpaulin`).'
        fi
    else
        FAILURES+=$'\n- No recognized project manifest (package.json, pyproject.toml, go.mod, Cargo.toml). Add one or set COVERAGE_CMD in `.prod-gates.sh` so 100% coverage can be enforced.'
    fi
fi

if [ -n "$COVERAGE_CMD" ]; then
    if ! run_logged "$COVERAGE_CMD" "$COVERAGE_LOG"; then
        FAILURES+=$'\n- Tests failed or coverage is below 100% (`'"$COVERAGE_CMD"$'`) — see '"$COVERAGE_LOG"$'.'
    elif [ "$PARSE_COVERAGE" = "1" ]; then
        parse_coverage_table "$COVERAGE_LOG"
        case $? in
            1) FAILURES+=$'\n- Coverage is below 100% — see '"$COVERAGE_LOG"$'.' ;;
            2) FAILURES+=$'\n- Could not parse coverage output to confirm 100% — see '"$COVERAGE_LOG"$'. Configure your test runner to print a coverage table or set COVERAGE_CMD in `.prod-gates.sh`.' ;;
        esac
    fi
fi

# -------- mutation testing (opt-in) --------

MUTATION_LOG="/tmp/claude-prod-gate-mutation.log"
: > "$MUTATION_LOG"

if [ -z "$MUTATION_CMD" ]; then
    if ls "$CWD"/stryker.conf.{json,mjs,cjs,js} >/dev/null 2>&1; then
        if [ -f "$CWD/bun.lockb" ] || [ -f "$CWD/bun.lock" ]; then
            MUTATION_CMD="bunx stryker run"
        else
            MUTATION_CMD="npx --no-install stryker run"
        fi
    elif [ -f "$CWD/pyproject.toml" ] && grep -q '\[tool.mutmut\]' "$CWD/pyproject.toml" 2>/dev/null; then
        MUTATION_CMD="mutmut run --CI"
    elif [ -f "$CWD/Cargo.toml" ] && command -v cargo-mutants >/dev/null 2>&1; then
        MUTATION_CMD="cargo mutants --in-diff --no-shuffle"
    elif [ -f "$CWD/go.mod" ] && command -v go-mutesting >/dev/null 2>&1; then
        MUTATION_CMD="go-mutesting ./..."
    fi
fi

if [ -n "$MUTATION_CMD" ]; then
    if ! run_logged "$MUTATION_CMD" "$MUTATION_LOG"; then
        FAILURES+=$'\n- Mutation testing detected surviving mutants (`'"$MUTATION_CMD"$'`) — see '"$MUTATION_LOG"$'. Strengthen assertions until mutants are killed; line coverage alone hides weak tests.'
    fi
fi

# -------- decide --------

if [ -n "$FAILURES" ]; then
    block "Production quality gates failed. You MUST resolve every failure below before this turn can complete — do not declare the task done until all gates pass:${FAILURES}"
fi

allow
