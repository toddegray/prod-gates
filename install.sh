#!/usr/bin/env bash
# Install prod-gates into ~/.claude/.
#
# Copies the agent and hook scripts, registers the Stop hook in settings.json
# (idempotently, with a timestamped backup), and verifies the result.
#
# Re-running upgrades in place. Safe to run any number of times.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_DIR="${CLAUDE_HOME:-$HOME/.claude}"
SETTINGS="$CLAUDE_DIR/settings.json"
HOOK_CMD='~/.claude/hooks/prod-gate.sh'

if ! command -v python3 >/dev/null 2>&1; then
    echo "error: python3 is required to merge settings.json safely. Install Python 3 and retry." >&2
    exit 1
fi

mkdir -p "$CLAUDE_DIR/agents" "$CLAUDE_DIR/hooks"

cp "$SCRIPT_DIR/agents/prod-reviewer.md" "$CLAUDE_DIR/agents/prod-reviewer.md"
cp "$SCRIPT_DIR/hooks/prod-gate.sh"      "$CLAUDE_DIR/hooks/prod-gate.sh"
cp "$SCRIPT_DIR/hooks/diff-hash.sh"      "$CLAUDE_DIR/hooks/diff-hash.sh"
chmod +x "$CLAUDE_DIR/hooks/prod-gate.sh" "$CLAUDE_DIR/hooks/diff-hash.sh"

if [ -f "$SETTINGS" ]; then
    cp "$SETTINGS" "${SETTINGS}.bak.$(date +%s)"
fi

python3 - "$SETTINGS" "$HOOK_CMD" <<'PY'
import json, os, sys

settings_path, hook_cmd = sys.argv[1], sys.argv[2]
settings = {}
if os.path.exists(settings_path):
    with open(settings_path) as f:
        text = f.read().strip()
    if text:
        try:
            settings = json.loads(text)
        except json.JSONDecodeError as e:
            sys.exit(f"error: {settings_path} is not valid JSON ({e}). Fix or remove it and retry.")

stop_hooks = settings.setdefault('hooks', {}).setdefault('Stop', [])

already = any(
    any(h.get('command') == hook_cmd for h in entry.get('hooks', []))
    for entry in stop_hooks
)
if not already:
    stop_hooks.append({
        'matcher': '',
        'hooks': [{'type': 'command', 'command': hook_cmd}],
    })

with open(settings_path, 'w') as f:
    json.dump(settings, f, indent=2)
    f.write('\n')

print('Stop hook registered.' if not already else 'Stop hook already registered (no change).')
PY

echo
echo "prod-gates installed to $CLAUDE_DIR"
echo "  agent:  $CLAUDE_DIR/agents/prod-reviewer.md"
echo "  hooks:  $CLAUDE_DIR/hooks/prod-gate.sh"
echo "          $CLAUDE_DIR/hooks/diff-hash.sh"
echo
echo "Restart any open Claude Code sessions (CLI, VS Code extension, Claude app Code tab) to load the new hook."
