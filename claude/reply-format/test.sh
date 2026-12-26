#!/bin/bash
# Tests for reply-check.py and reply-wrap.py. Run: bash test.sh
set -u
here="$(cd "$(dirname "$0")" && pwd)"
fail=0
check() { # name, expect (block|pass), json, [args]
  out=$(printf '%s' "$3" | python3 "$here/reply-check.py" ${4:-})
  got=pass; [[ "$out" == *'"block"'* ]] && got=block
  if [ "$got" = "$2" ]; then echo "ok   $1"; else echo "FAIL $1: got $got: $out"; fail=1; fi
}
msg() { python3 -c 'import json,sys; print(json.dumps({"session_id":"none","last_assistant_message":sys.argv[1],"background_tasks":[]}))' "$1"; }

check "good reply" pass "$(msg $'Fix ready.\n🟢 Merge (Review 2/2):\n🔗 https://github.com/o/r/pull/1\nClose: no. Merge watch runs.')"
check "bare link line" block "$(msg $'Fix ready.\nhttps://github.com/o/r/pull/1\nClose: no. x')"
check "no close line" block "$(msg $'Fix ready.\nMerge it.')"
check "nothing changed" block "$(msg $'Nothing changed: PR 740 still open.\nClose: no. Watch runs.')"
check "see above" block "$(msg $'Run the command above.\nClose: no. Key missing.')"
check "close session prose" block "$(msg $'Done. You can close this session.\nClose: yes')"
check "worktree report" block "$(msg $'I removed the three worktrees and branches.\nClose: yes')"
check "preview none" block "$(msg $'Preview: none (no page).\nClose: no. Merge waits.')"
check "phrase inside code ok" pass "$(msg $'Paste:\n```\necho nothing changed\n```\nClose: no. Paste waits.')"
check "stop_hook_active passes" pass '{"stop_hook_active":true,"last_assistant_message":"no close"}'
check "empty reply passes" pass '{"last_assistant_message":""}'
check "close yes with running task" block '{"last_assistant_message":"Done.\nClose: yes","background_tasks":[{"type":"shell","status":"running","description":"pr-watch"}]}'
long=$(python3 -c 'print("word "*30)')
check "long line, no --width" pass "$(msg "$long"$'\nClose: no. x')"
check "long line, --width" block "$(msg "$long"$'\nClose: no. x')" --width
check "long URL alone ok" pass "$(msg "🔗 https://example.com/$(python3 -c 'print("a"*120)')"$'\nClose: no. x')" --width
check "bad json passes" pass 'not json'

# owner asked yes or no: first line must answer
tr=$(mktemp)
printf '%s\n' '{"type":"user","message":{"content":"Is it done? Yes or no?"}}' '{"type":"user","message":{"content":[{"type":"tool_result","content":"x"}]}}' > "$tr"
yn() { python3 -c 'import json,sys; print(json.dumps({"session_id":"none","transcript_path":sys.argv[2],"last_assistant_message":sys.argv[1],"background_tasks":[]}))' "$1" "$tr"; }
check "yes/no asked, answered" pass "$(yn $'Yes. Search matches the agents.\nClose: no. x')"
check "yes/no asked, not answered" block "$(yn $'Console search fix shipped in 0.67.0.\nClose: no. x')"
printf '%s\n' '{"type":"user","message":{"content":"<pasted_content id=\"1\">Done? Yes or no?</pasted_content>"}}' > "$tr"
check "pasted yes/no asked, not answered" block "$(yn $'Fix shipped in 0.67.0.\nClose: no. x')"
printf '%s\n' '{"type":"user","message":{"content":"Done? Yes or no?"}}' '{"type":"user","message":{"content":"<task-notification>pr-watch exited</task-notification>"}}' > "$tr"
check "old yes/no does not carry over" pass "$(yn $'Watch restarted.\nClose: no. x')"
printf '%s\n' '{"type":"user","message":{"content":"status?"}}' > "$tr"
check "no yes/no asked" pass "$(yn $'Search fix ready.\nClose: no. x')"
printf '%s\n' '{"type":"user","message":{"content":"Is it done? Yes or no?"}}' '{"type":"user","message":{"content":"<task-notification>watch ended</task-notification>"}}' > "$tr"
check "older yes/no, notification turn" pass "$(yn $'Watch restarted.\nClose: no. x')"
printf '%s\n' '{"type":"event_msg","payload":{"type":"user_message","message":"Works? Yes or no?"}}' > "$tr"
check "codex yes/no asked, not answered" block "$(yn $'Search fix ready.\nClose: no. x')"
rm -f "$tr"
# shipped work needs the owner's smoke test
check "merged without smoke test" block "$(msg $'Fix merged and deployed.\nClose: yes')"
check "not merged yet" pass "$(msg $'Fix not merged yet. Review runs.\nClose: no. x')"
check "merged with smoke test" pass "$(msg $'Yes. Fix is live.\n🟢 Smoke test: open the page, type a code.\nClose: yes')"
# wall of text
wall=$(python3 -c 'print("\n".join("line %d" % i for i in range(25)))')
links=$(python3 -c 'print("\n".join("🟢 do %d\n🔗 https://x.io/%d" % (i,i) for i in range(9)))')
check "many actions with links ok" pass "$(msg "$links"$'\nClose: no. x')"
check "wall of text" block "$(msg "$wall"$'\nClose: no. x')"
# each PR link adds room for its plain lines
prs=$(python3 -c 'print("\n".join("%d. PR line\n   what was wrong\n   what it does\n🔗 https://github.com/o/r/pull/%d" % (i, i) for i in range(6)))')
check "PR list over 20 lines" pass "$(msg "$prs"$'\nClose: no. x')"

# reply-wrap
w() { python3 -c 'import json,sys; print(json.dumps({"message_id":"t1","index":0,"final":True,"delta":sys.argv[1]}))' "$1" | python3 "$here/reply-wrap.py"; }
out=$(w "- $long")
python3 -c 'import json,sys; d=json.loads(sys.argv[1])["hookSpecificOutput"]["displayContent"]; ls=d.split("\n"); assert all(len(l)<=90 for l in ls), ls; assert ls[1].startswith("  w"), ls; print("ok   wrap keeps list indent")' "$out" || fail=1
for n in $(seq 25 40); do
  out=$(w "$(python3 -c 'import sys; print("ab "*int(sys.argv[1])+"- 10 then # tag 3. x "+"more "*30)' $n)")
  python3 -c 'import json,re,sys; ls=json.loads(sys.argv[1])["hookSpecificOutput"]["displayContent"].split("\n")[1:]; assert not any(re.match(r"\s*([-*+]|\d+[.)]|#+|>)(\s|$)", l) for l in ls), ls' "$out" \
    || { echo "FAIL wrap starts a Markdown block at $n"; fail=1; }
done
echo "ok   wrap never starts a Markdown block"
out=$(w $'```\n'"$long"$'\n```')
[ -z "$out" ] && echo "ok   wrap skips code" || { echo "FAIL wrap code: $out"; fail=1; }
out=$(w "short line")
[ -z "$out" ] && echo "ok   wrap leaves short text" || { echo "FAIL short: $out"; fail=1; }
exit $fail
