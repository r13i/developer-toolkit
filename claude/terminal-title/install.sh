#!/bin/bash
# Install the terminal title hook for Claude Code on this machine.
# Safe to run again: it replaces its own hook entry and keeps every other setting.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
hooks_dir="$HOME/.claude/hooks"
settings="$HOME/.claude/settings.json"
hook_cmd="$hooks_dir/title-hook.sh 2>/dev/null || true"

command -v jq >/dev/null || { echo "install: jq is required (brew install jq)" >&2; exit 1; }

mkdir -p "$hooks_dir"
chmod +x "$here/set-title.sh" "$here/title-hook.sh"
ln -sf "$here/set-title.sh" "$hooks_dir/set-title.sh"
ln -sf "$here/title-hook.sh" "$hooks_dir/title-hook.sh"

[ -f "$settings" ] || echo '{}' > "$settings"
# Keep the first backup: a later run would otherwise save already-changed settings.
[ -f "$settings.bak" ] || cp "$settings" "$settings.bak"

# Drop earlier entries of this hook (any version), then add the current one.
tmp=$(mktemp)
jq --arg cmd "$hook_cmd" '
  .hooks.UserPromptSubmit = (
    [(.hooks.UserPromptSubmit // [])[]
      | .hooks = ((.hooks // []) | map(select((.command // "") | test("title-hook\\.sh|herdr-title\\.sh") | not)))
      | select(.hooks | length > 0)]
    + [{hooks: [{type: "command", command: $cmd, timeout: 5}]}]
  )' "$settings" > "$tmp"
jq -e . "$tmp" >/dev/null && mv "$tmp" "$settings"

echo "Installed. Hook: $hook_cmd"
echo "Backup of the old settings: $settings.bak"
