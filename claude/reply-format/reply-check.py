#!/usr/bin/env python3
"""Stop hook for Claude Code and Codex: check the agent's final reply against the reply format.

Reads the Stop hook JSON on stdin. When the reply breaks the format, it returns
{"decision": "block", "reason": ...}, so the agent writes a corrected reply at once.
It blocks once per turn at most (stop_hook_active), and never on its own errors.

Checks:
- noise phrases the owner never wants to read (see NOISE)
- last line is a `Close:` line
- a line that is only a link has the 🔗 prefix
- `Close: yes` while the session still has open todos or running background work (Claude Code)
- the owner asked "yes or no" (or "... or not?") and the first line does not start with Yes/No
- a reply that reports work as merged, deployed or live without a smoke test for the owner
- a wall of text: more than MAX_LINES non-empty lines outside code blocks
- lines over the width limit, outside code blocks (only with --width; Claude Code wraps the
  display with reply-wrap.py instead)
"""
import json
import re
import sys
from pathlib import Path

WIDTH = 90
MAX_LINES = 20  # longer content belongs on a local page (rules section "Steps, links, pages")

# The owner asks for a hard yes/no this way. English only: the owner writes in English.
YES_NO_ASK = re.compile(r"\byes or no\b|\bor not\s*\?", re.I)
YES_NO = re.compile(r"^\W*(yes|no)\b", re.I)
# Group 1 catches a word that makes the state negated or future ("not merged", "once merged").
SHIPPED = re.compile(r"\b(?:(not|never|once|when|until|unless|before|after|isn't|wasn't|be)\s+(?:yet\s+)?)?"
                     r"(merged|deployed|is live|now live|went live)\b", re.I)
SMOKE = re.compile(r"\bsmoke[- ]test", re.I)
NOT_OWNER = re.compile(r"\s*<(task-notification|command-|local-command|system-reminder|"
                       r"cross-session-message|agent-message|bash-)")

# Each entry: (pattern, what to do instead). Matched case-insensitively outside code blocks.
NOISE = [
    (r"\bnothing (has )?changed\b", "a reply that changes nothing for the owner is no reply"),
    (r"\b(see|listed|steps?|link|command)s? above\b|\bas before\b|\bfrom my (last|earlier|previous) message\b",
     "repeat the action, link or command in this reply"),
    (r"\brecap\b", "no recaps"),
    (r"\b(you can|do not|don'?t) close (this|the) session\b", "use the `Close:` line"),
    (r"\bremov\w* .{0,40}\bworktrees?\b|\bworktrees? .{0,20}\bremoved\b", "cleanup is one line: `Cleanup done.`"),
    (r"\bno server `?\.env`? change\b", "say nothing when there is no change"),
    (r"\bpreview: none\b", "no preview: no line"),
]

FENCE = re.compile(r"^\s*(```|~~~)")
URL_ONLY = re.compile(r"^\s*(?:🔗\s*)?(\S+://\S+|!?\s*\S+)\s*$")
# A line that is only a URL (optionally a bullet), with no 🔗 in front.
BARE_URL = re.compile(r"^\s*(?:[-*+]\s+)?<?https?://\S+>?\s*$")
CLOSE = re.compile(r"^\W*close:\W*(yes|no)\b", re.I)  # \W* lets "**Close:** no" match


def prose_lines(text):
    """Lines outside fenced code blocks."""
    out, in_code = [], False
    for line in text.splitlines():
        if FENCE.match(line):
            in_code = not in_code
            continue
        if not in_code:
            out.append(line)
    return out


def open_todos(session_id):
    """Claude Code task list items not completed. Empty when the list cannot be read."""
    if not session_id:
        return []
    folder = Path.home() / ".claude" / "tasks" / session_id
    items = []
    for f in sorted(folder.glob("*.json")):
        try:
            t = json.loads(f.read_text())
        except (OSError, ValueError):
            continue
        if t.get("status") not in ("completed", "deleted"):
            items.append(t.get("subject") or t.get("id") or f.stem)
    return items


def last_user_text(path):
    """The owner's last typed message from the transcript, or "" when it cannot be read."""
    if not path:
        return ""
    try:
        # errors="replace": a half-written UTF-8 character at the end of a transcript that is
        # still being appended must not raise and turn off every other check.
        lines = Path(path).read_text(encoding="utf-8", errors="replace").splitlines()[-400:]
    except OSError:
        return ""
    for raw in reversed(lines):
        try:
            e = json.loads(raw)
        except ValueError:
            continue
        p = e.get("payload") or {}
        if e.get("type") == "event_msg" and p.get("type") == "user_message":  # Codex rollout
            return p.get("message") or ""
        if e.get("type") != "user" or e.get("isSidechain") or e.get("isMeta"):
            continue
        c = (e.get("message") or {}).get("content")
        if isinstance(c, list):
            c = " ".join(b.get("text", "") for b in c if isinstance(b, dict) and b.get("type") == "text")
        if isinstance(c, str) and c.strip():
            # The newest prompt decides. A harness wrapper (task notification, command, another
            # session) is not the owner asking, so an older question must not carry over.
            # A paste (<pasted_content>) is the owner's own prompt.
            return "" if NOT_OWNER.match(c) else c
    return ""


def problems(event, check_width):
    text = (event.get("last_assistant_message") or "").strip()
    if not text:
        return []
    lines = prose_lines(text)
    body = "\n".join(lines)
    found = []
    for pattern, fix in NOISE:
        m = re.search(pattern, body, re.I)
        if m:
            found.append(f'"{m.group(0)}": {fix}')
    bare = [l for l in lines if BARE_URL.match(l)]
    if bare:
        found.append(f"{len(bare)} link line(s) without the 🔗 prefix: write `🔗 https://...`")
    last = next((l for l in reversed(text.splitlines()) if l.strip()), "")
    m = CLOSE.match(last)
    if not m:
        found.append("last line must be `Close: yes` or `Close: no. <what is open or runs>`")
    elif m.group(1).lower() == "yes":
        todos = open_todos(event.get("session_id"))
        running = [t.get("description") or t.get("type") or "background task" for t in event.get("background_tasks") or []
                   if str(t.get("status", "running")).lower() in ("running", "pending", "in_progress")]
        if todos or running:
            what = ", ".join((todos + running)[:3])
            found.append(f"`Close: yes` but still open or running: {what}")
    first = next((l for l in lines if l.strip()), "")
    if YES_NO_ASK.search(last_user_text(event.get("transcript_path"))) and not YES_NO.match(first):
        found.append('the owner asked yes or no: the first line starts with "Yes" or "No"')
    shipped = any(not m.group(1) for m in SHIPPED.finditer(body))
    if shipped and not SMOKE.search(body):
        found.append("work is merged, deployed or live: add the owner's smoke test (link, what to "
                     "type or click, what they should see)")
    # Link lines are required next to each open action (rules 9 to 11), so they do not count.
    filled = [l for l in lines if l.strip() and not l.lstrip().startswith("🔗")]
    # Every listed PR gets its 2 or 3 plain lines plus a screenshots line (rules 5 and
    # Handover), so each PR link raises the cap by 4: the cap never pushes those lines out.
    prs = len(set(re.findall(r"github\.com/[\w.-]+/[\w.-]+/pull/\d+", body)))
    cap = MAX_LINES + 4 * prs
    if len(filled) > cap:
        found.append(f"{len(filled)} lines: cut to {cap} or fewer, put long content on a local page")
    if check_width:
        long = [l for l in lines if len(l) > WIDTH and not URL_ONLY.match(l)
                and not l.lstrip().startswith("|")]  # table rows cannot wrap
        if long:
            found.append(f"{len(long)} line(s) over {WIDTH} characters: hard wrap them")
    return found


def main():
    check_width = "--width" in sys.argv[1:]
    try:
        event = json.load(sys.stdin)
    except ValueError:
        return
    if event.get("stop_hook_active"):
        return
    found = problems(event, check_width)
    if not found:
        return
    reason = ("Reply format (rules section 0): rewrite your last reply, caveman style, signal only. "
              "Fix: " + "; ".join(found) + ". Send only the corrected reply.")
    print(json.dumps({"decision": "block", "reason": reason}))


if __name__ == "__main__":
    try:
        main()
    except Exception as e:  # a broken check must never stop the agent
        print(f"reply-check: {e}", file=sys.stderr)
