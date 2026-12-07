#!/bin/bash
# Claude Code UserPromptSubmit hook: show Claude the terminal's current title
# and the command to change it, so the title follows the session's main task.
# Prints nothing it cannot help with; never blocks the prompt.
# Installed as a symlink next to set-title.sh, so its own folder holds the setter.
here="$(cd "$(dirname "$0")" && pwd)"
setter="$here/set-title.sh"
[ -x "$setter" ] || exit 0

current=$("$setter" --get 2>/dev/null)

msg="Terminal title is now: \"${current:-not set}\". If it does not name the main task of this session (or the main task changed), set it in this turn, without mentioning it: $setter \"<3 to 6 word title>\". Otherwise do nothing and do not mention it."
jq -n --arg m "$msg" '{hookSpecificOutput: {hookEventName: "UserPromptSubmit", additionalContext: $m}}'
