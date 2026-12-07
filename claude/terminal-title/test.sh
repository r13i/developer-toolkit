#!/bin/bash
# Checks that need no live terminal. Run: ./test.sh
set -u
here="$(cd "$(dirname "$0")" && pwd)"
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

for f in set-title.sh title-hook.sh install.sh; do
  check "$f parses" "bash -n '$here/$f'"
done

plain() { env -u HERDR_ENV -u HERDR_WORKSPACE_ID -u ITERM_SESSION_ID XDG_STATE_HOME="$1" "${@:2}" </dev/null; }
state=$(mktemp -d)

check "empty title is refused" "! plain '$state' '$here/set-title.sh' \$'\\x1b\\x07' 2>/dev/null"
check "no reachable terminal fails loudly" "! plain '$state' '$here/set-title.sh' 'Some title' 2>/dev/null"
mkdir -p "$state/claude-title"; echo "Title of another session" > "$state/claude-title/tty-??"
check "no tty: never reads another session's title" "[ -z \"\$(plain '$state' '$here/set-title.sh' --get)\" ]"
rm -rf "$state/claude-title"
check "--get is empty when nothing was set" "[ -z \"\$(plain '$state' '$here/set-title.sh' --get)\" ]"

home=$(mktemp -d)
mkdir -p "$home/.claude"
cat > "$home/.claude/settings.json" <<'JSON'
{"model": "keep-me",
 "hooks": {"UserPromptSubmit": [{"hooks": [{"type": "command", "command": "~/.claude/hooks/herdr-title.sh"}]},
                                {"hooks": [{"type": "command", "command": "other-hook.sh"}]},
                                {"matcher": "no-hooks-array"}]}}
JSON
HOME="$home" "$here/install.sh" >/dev/null && HOME="$home" "$here/install.sh" >/dev/null
s="$home/.claude/settings.json"
check "install keeps other settings" "[ \"\$(jq -r .model '$s')\" = keep-me ]"
check "install keeps other hooks" "jq -e '[.hooks.UserPromptSubmit[].hooks[].command] | index(\"other-hook.sh\")' '$s' >/dev/null"
check "install handles an entry with no hooks array" "jq -e . '$s' >/dev/null && [ \"\$(jq -r .model '$s')\" = keep-me ]"
check "install twice leaves one title hook" "[ \"\$(jq '[.hooks.UserPromptSubmit[].hooks[].command | select(test(\"title-hook|herdr-title\"))] | length' '$s')\" = 1 ]"

home2=$(mktemp -d); mkdir -p "$home2/.claude"; echo '{"model": "original"}' > "$home2/.claude/settings.json"
HOME="$home2" "$here/install.sh" >/dev/null && HOME="$home2" "$here/install.sh" >/dev/null
check "second install keeps the original backup" "[ \"\$(jq -r .model '$home2/.claude/settings.json.bak')\" = original ] && ! jq -e .hooks '$home2/.claude/settings.json.bak' >/dev/null"
rm -rf "$home2"

out=$(echo '{}' | HOME="$home" "$home/.claude/hooks/title-hook.sh")
check "hook prints valid UserPromptSubmit JSON" "echo '$out' | jq -e '.hookSpecificOutput.hookEventName == \"UserPromptSubmit\"' >/dev/null"
check "hook names the setter path" "echo '$out' | grep -q '$home/.claude/hooks/set-title.sh'"

rm -rf "$state" "$home"
exit $fail
