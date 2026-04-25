#!/usr/bin/env bash
# Run every test-*.sh in this directory and report an overall pass/fail.

set -uo pipefail
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

FAILED_FILES=()
for script in "$SELF_DIR"/test-*.sh; do
    echo
    if ! bash "$script"; then
        FAILED_FILES+=("$(basename "$script")")
    fi
done

echo
echo "========================================"
if [ "${#FAILED_FILES[@]}" -eq 0 ]; then
    echo "All test files passed."
    exit 0
else
    echo "Failed test files:"
    printf '  - %s\n' "${FAILED_FILES[@]}"
    exit 1
fi
