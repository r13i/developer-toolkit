#!/bin/bash
# Set the title of the terminal this Claude Code session runs in.
#   set-title.sh "Task title"   set it
#   set-title.sh --get          print the current title (empty when unknown)
#
# Works in Herdr (workspace label), iTerm2 (session name) and any terminal
# that reads the standard title escape sequence. The last title is kept per
# terminal in $XDG_STATE_HOME/claude-title, so --get works where the terminal
# cannot be asked.
set -u

state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/claude-title"

# One key per terminal: the Herdr workspace, the iTerm2 session, or the tty.
# Empty when none is known (Claude's shells often have no tty: "??"), so two
# sessions never share one saved title.
terminal_key() {
  if [ "${HERDR_ENV:-}" = "1" ] && [ -n "${HERDR_WORKSPACE_ID:-}" ]; then
    echo "herdr-$HERDR_WORKSPACE_ID"
  elif [ -n "${ITERM_SESSION_ID:-}" ]; then
    echo "iterm-${ITERM_SESSION_ID#*:}"
  else
    local t
    t=$(ps -o tty= -p "$PPID" 2>/dev/null | tr -d ' ')
    case "$t" in ""|"?"*) ;; *) echo "tty-$t" ;; esac
  fi
}

get_title() {
  if [ "${HERDR_ENV:-}" = "1" ] && [ -n "${HERDR_WORKSPACE_ID:-}" ] && command -v herdr >/dev/null; then
    herdr workspace get "$HERDR_WORKSPACE_ID" 2>/dev/null | jq -r '.result.workspace.label // empty'
    return
  fi
  local key
  key=$(terminal_key)
  [ -n "$key" ] && cat "$state_dir/$key" 2>/dev/null
  return 0
}

# iTerm2 fallback when /dev/tty is not available (Claude's tool shell has none).
iterm_rename() {
  local id="${ITERM_SESSION_ID#*:}" result
  result=$(osascript - "$id" "$1" 2>/dev/null <<'APPLESCRIPT'
on run argv
  set targetId to item 1 of argv
  set newName to item 2 of argv
  tell application "iTerm2"
    repeat with w in windows
      repeat with t in tabs of w
        repeat with s in sessions of t
          if unique id of s is targetId then
            tell s to set name to newName
            return "renamed"
          end if
        end repeat
      end repeat
    end repeat
  end tell
  return "not found"
end run
APPLESCRIPT
)
  [ "$result" = "renamed" ]
}

set_title() {
  local title="$1"
  # Plain text only: drop control characters.
  title=$(printf '%s' "$title" | tr -d '\000-\037\177')
  [ -n "$title" ] || { echo "set-title: empty title" >&2; return 2; }

  if [ "${HERDR_ENV:-}" = "1" ] && [ -n "${HERDR_WORKSPACE_ID:-}" ] && command -v herdr >/dev/null; then
    herdr workspace rename "$HERDR_WORKSPACE_ID" "$title" >/dev/null || return 1
  elif { printf '\033]0;%s\007' "$title" > /dev/tty; } 2>/dev/null; then
    :
  elif [ -n "${ITERM_SESSION_ID:-}" ] && pgrep -xq iTerm2; then
    iterm_rename "$title" || return 1
  else
    echo "set-title: no way to reach this terminal" >&2
    return 1
  fi

  local key
  key=$(terminal_key)
  [ -z "$key" ] || { mkdir -p "$state_dir" && printf '%s\n' "$title" > "$state_dir/$key"; }
  echo "title: $title"
}

case "${1:-}" in
  --get) get_title ;;
  ""|-h|--help) sed -n '2,4p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
  *) set_title "$*" ;;
esac
