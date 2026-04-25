#!/usr/bin/env bash
# Tests for install.sh and uninstall.sh using a fake CLAUDE_HOME.

set -uo pipefail
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/helpers.sh
source "$SELF_DIR/lib/helpers.sh"

echo "-- install.sh / uninstall.sh --"

test_case "fresh install creates agent and hook files"
home="$(mktempd)"
CLAUDE_HOME="$home" bash "$INSTALL_BIN" >/dev/null
[ -f "$home/agents/prod-reviewer.md" ] && \
[ -x "$home/hooks/prod-gate.sh" ] && \
[ -x "$home/hooks/diff-hash.sh" ] && pass \
    || fail "expected files not found or not executable"

test_case "fresh install registers Stop hook in settings.json"
home="$(mktempd)"
CLAUDE_HOME="$home" bash "$INSTALL_BIN" >/dev/null
count="$(python3 -c "
import json
s = json.load(open('$home/settings.json'))
hooks = s.get('hooks', {}).get('Stop', [])
n = sum(1 for e in hooks for h in e.get('hooks', []) if h.get('command') == '~/.claude/hooks/prod-gate.sh')
print(n)
")"
assert_eq "1" "$count" "single Stop hook registered"

test_case "re-install is idempotent (no duplicate hook)"
home="$(mktempd)"
CLAUDE_HOME="$home" bash "$INSTALL_BIN" >/dev/null
CLAUDE_HOME="$home" bash "$INSTALL_BIN" >/dev/null
count="$(python3 -c "
import json
s = json.load(open('$home/settings.json'))
hooks = s.get('hooks', {}).get('Stop', [])
n = sum(1 for e in hooks for h in e.get('hooks', []) if h.get('command') == '~/.claude/hooks/prod-gate.sh')
print(n)
")"
assert_eq "1" "$count" "still exactly one hook after re-install"

test_case "install preserves pre-existing settings"
home="$(mktempd)"
mkdir -p "$home"
cat > "$home/settings.json" <<'JSON'
{
  "permissions": {"allow": ["Bash(ls:*)"]},
  "env": {"FOO": "bar"}
}
JSON
CLAUDE_HOME="$home" bash "$INSTALL_BIN" >/dev/null
python3 -c "
import json, sys
s = json.load(open('$home/settings.json'))
assert s['permissions']['allow'] == ['Bash(ls:*)'], 'permissions lost'
assert s['env']['FOO'] == 'bar', 'env lost'
assert any(
    h.get('command') == '~/.claude/hooks/prod-gate.sh'
    for e in s['hooks']['Stop']
    for h in e['hooks']
), 'hook not added'
" && pass || fail "install did not preserve pre-existing settings"

test_case "install creates a timestamped backup of an existing settings.json"
home="$(mktempd)"
mkdir -p "$home"
printf '{"permissions":{"allow":[]}}\n' > "$home/settings.json"
CLAUDE_HOME="$home" bash "$INSTALL_BIN" >/dev/null
backup_count="$(ls "$home"/settings.json.bak.* 2>/dev/null | wc -l | tr -d ' ')"
assert_eq "1" "$backup_count" "one backup created"

test_case "uninstall removes files and hook registration but keeps other settings"
home="$(mktempd)"
mkdir -p "$home"
cat > "$home/settings.json" <<'JSON'
{"permissions": {"allow": ["Bash(ls:*)"]}}
JSON
CLAUDE_HOME="$home" bash "$INSTALL_BIN" >/dev/null
CLAUDE_HOME="$home" bash "$UNINSTALL_BIN" >/dev/null
[ ! -f "$home/agents/prod-reviewer.md" ] && \
[ ! -f "$home/hooks/prod-gate.sh" ] && \
[ ! -f "$home/hooks/diff-hash.sh" ] && pass \
    || fail "files not removed"

test_case "uninstall preserves unrelated settings"
home="$(mktempd)"
mkdir -p "$home"
cat > "$home/settings.json" <<'JSON'
{"permissions": {"allow": ["Bash(ls:*)"]}, "env": {"X": "Y"}}
JSON
CLAUDE_HOME="$home" bash "$INSTALL_BIN" >/dev/null
CLAUDE_HOME="$home" bash "$UNINSTALL_BIN" >/dev/null
python3 -c "
import json
s = json.load(open('$home/settings.json'))
assert s['permissions']['allow'] == ['Bash(ls:*)']
assert s['env']['X'] == 'Y'
assert 'Stop' not in s.get('hooks', {}), 'Stop key lingered'
" && pass || fail "unrelated settings not preserved"

report
