#!/usr/bin/env bash
# Canonical diff-hash for prod-gates.
#
# Both the Stop hook and the prod-reviewer subagent compute the blessing key
# by piping the working-tree diff (tracked + untracked) through this script.
# Sharing the script eliminates the chance of a hash mismatch from subtle
# argument differences.
#
# Usage:  diff-hash.sh [PATH]
#   PATH defaults to $PWD. The script must be invoked inside (or pointed at)
#   a git repository.
#
# Exit:   0 on success, prints the SHA-1 of the diff to stdout.
#         Non-zero on any failure, prints nothing.

set -uo pipefail

repo="${1:-$PWD}"

if ! git -C "$repo" rev-parse --git-dir >/dev/null 2>&1; then
    exit 1
fi

# Tracked changes against HEAD, then untracked files diffed from /dev/null.
# Untracked paths come from git ls-files (relative paths) and we re-enter the
# repo before each diff so paths printed inside the diff are stable.
{
    git -C "$repo" diff HEAD 2>/dev/null
    git -C "$repo" ls-files --others --exclude-standard 2>/dev/null \
        | while IFS= read -r path; do
            [ -n "$path" ] || continue
            ( cd "$repo" && git diff --no-index --no-color /dev/null "$path" 2>/dev/null )
        done
} | shasum | awk '{print $1}'
