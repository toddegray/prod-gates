#!/usr/bin/env bash
# Canonical diff-hash for prod-gates.
#
# The hash covers ONLY changes to source-code files (tracked diff +
# untracked code files). Test artifacts, coverage reports, build outputs,
# documentation tweaks, and other non-source noise do NOT affect it. This
# is what keeps the prod-reviewer blessing valid across the test runs that
# the Stop hook itself triggers — the gate would otherwise loop forever.
#
# Usage:  diff-hash.sh [PATH]
#   PATH defaults to $PWD. Must be inside (or point at) a git repository.
#
# Exit:   0 + SHA-1 on stdout when successful.
#         1 (silent) when the path is not a git repository.

set -uo pipefail

repo="${1:-$PWD}"

# Source-code extensions worth gating on. Keep in lock-step with the same
# pattern in hooks/prod-gate.sh — the hash and the gate-0 check must agree
# on what counts as code, otherwise a change can trip the gate without
# affecting the hash (or vice versa).
CODE_RE='\.(ts|tsx|js|jsx|mjs|cjs|py|go|rs|rb|java|kt|swift|c|cc|cpp|h|hpp|m|mm|cs|php|lua|sh|bash)$'

if ! git -C "$repo" rev-parse --git-dir >/dev/null 2>&1; then
    exit 1
fi

{
    # Tracked code changes against HEAD, scoped per-file so non-code paths
    # (README, package.json, configs) never enter the digest. Sorted under
    # the C locale so the hash is stable across machines.
    git -C "$repo" diff HEAD --name-only 2>/dev/null \
        | grep -E "$CODE_RE" \
        | LC_ALL=C sort \
        | while IFS= read -r path; do
            git -C "$repo" diff HEAD --no-color -- "$path" 2>/dev/null
        done

    # Untracked code files only. Coverage dirs, .pytest_cache, htmlcov,
    # build outputs, log files, and other test or build artifacts are
    # skipped because they don't match CODE_RE — the whole point of this
    # filter is to keep the blessing valid across test runs.
    git -C "$repo" ls-files --others --exclude-standard 2>/dev/null \
        | grep -E "$CODE_RE" \
        | LC_ALL=C sort \
        | while IFS= read -r path; do
            ( cd "$repo" && git diff --no-index --no-color /dev/null "$path" 2>/dev/null )
        done
} | shasum | awk '{print $1}'
