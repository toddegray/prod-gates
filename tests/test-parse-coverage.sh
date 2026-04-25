#!/usr/bin/env bash
# Tests for the parse_coverage_table awk function inside prod-gate.sh.
# We extract the function by sourcing the hook without executing its main body.

set -uo pipefail
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/helpers.sh
source "$SELF_DIR/lib/helpers.sh"

# Extract just the parse_coverage_table function from prod-gate.sh so we can
# exercise it without running the whole hook.
PARSER_SCRIPT="$(mktempd)/parser.sh"
awk '
    /^parse_coverage_table\(\) \{/ { grab = 1 }
    grab { print }
    grab && /^\}/ { grab = 0 }
' "$HOOK_BIN" > "$PARSER_SCRIPT"
# shellcheck source=/dev/null
source "$PARSER_SCRIPT"

echo "-- parse_coverage_table --"

make_log() {
    local f
    f="$(mktempd)/cov.log"
    printf '%s\n' "$1" > "$f"
    printf '%s' "$f"
}

test_case "jest-style: 100% across all columns → exit 0"
log="$(make_log '
-----------|---------|----------|---------|---------|-------------------
File       | % Stmts | % Branch | % Funcs | % Lines | Uncovered Line #s
-----------|---------|----------|---------|---------|-------------------
All files  |   100   |   100    |   100   |   100   |
-----------|---------|----------|---------|---------|-------------------
')"
parse_coverage_table "$log"; assert_exit 0 $? "100% jest"

test_case "jest-style: any column < 100 → exit 1"
log="$(make_log '
All files  |   100   |   85.7   |   100   |   100   |
')"
parse_coverage_table "$log"; assert_exit 1 $? "<100 jest"

test_case "bun-style: 100.00 → exit 0"
log="$(make_log '
-------|---------|---------|-------------------
File   | % Funcs | % Lines | Uncovered Line #s
-------|---------|---------|-------------------
All files | 100.00 | 100.00 |
-------|---------|---------|-------------------
')"
parse_coverage_table "$log"; assert_exit 0 $? "100 bun"

test_case "go tool cover: 100.0% → exit 0"
log="$(make_log 'total:                    (statements)         100.0%')"
parse_coverage_table "$log"; assert_exit 0 $? "100 go"

test_case "go tool cover: 85.3% → exit 1"
log="$(make_log 'total:                    (statements)         85.3%')"
parse_coverage_table "$log"; assert_exit 1 $? "<100 go"

test_case "no recognizable row → exit 2"
log="$(make_log 'some unrelated output without coverage data')"
parse_coverage_table "$log"; assert_exit 2 $? "no row"

test_case "ANSI color codes do not break parsing"
# printf interprets \x1b as ESC
log="$(mktempd)/cov.log"
printf 'All files  | \x1b[32m100\x1b[0m | \x1b[32m100\x1b[0m |\n' > "$log"
parse_coverage_table "$log"; assert_exit 0 $? "ansi 100"

report
