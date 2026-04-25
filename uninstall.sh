#!/usr/bin/env bash
# Uninstall prod-gates.
#
# Removes the agent and hook scripts, deregisters the Stop hook in
# settings.json (with a timestamped backup), and reports what was removed.

set -euo pipefail

CLAUDE_DIR="${CLAUDE_HOME:-$HOME/.claude}"
SETTINGS="$CLAUDE_DIR/settings.json"
HOOK_CMD='~/.claude/hooks/prod-gate.sh'

if ! command -v python3 >/dev/null 2>&1; then
    echo "error: python3 is required to edit settings.json safely. Install Python 3 and retry." >&2
    exit 1
fi

rm -f "$CLAUDE_DIR/agents/prod-reviewer.md" \
      "$CLAUDE_DIR/hooks/prod-gate.sh" \
      "$CLAUDE_DIR/hooks/diff-hash.sh"

if [ -f "$SETTINGS" ]; then
    cp "$SETTINGS" "${SETTINGS}.bak.$(date +%s)"
    python3 - "$SETTINGS" "$HOOK_CMD" <<'PY'
import json, os, sys

settings_path, hook_cmd = sys.argv[1], sys.argv[2]
with open(settings_path) as f:
    settings = json.load(f)

stop_hooks = settings.get('hooks', {}).get('Stop', [])
filtered = []
for entry in stop_hooks:
    entry['hooks'] = [h for h in entry.get('hooks', []) if h.get('command') != hook_cmd]
    if entry['hooks']:
        filtered.append(entry)

if filtered:
    settings['hooks']['Stop'] = filtered
elif 'hooks' in settings:
    settings['hooks'].pop('Stop', None)
    if not settings['hooks']:
        settings.pop('hooks')

with open(settings_path, 'w') as f:
    json.dump(settings, f, indent=2)
    f.write('\n')

print('Stop hook deregistered.')
PY
fi

echo
echo "prod-gates removed from $CLAUDE_DIR"
echo "Restart any open Claude Code sessions to drop the hook."
