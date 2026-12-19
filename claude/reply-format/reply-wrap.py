#!/usr/bin/env python3
"""Claude Code MessageDisplay hook: wrap assistant text at 90 columns on screen.

Display only: the transcript and what Claude sees keep the original text.
Skips code blocks, table rows, and lines that are a single token (a URL, a path).
Continuation lines keep the list or quote indent. On any error the original shows.
Claude Code sends each delta as whole lines (only the final one may end mid-line),
so each line is measured whole.
"""
import json
import re
import sys
import tempfile
import textwrap
from pathlib import Path

WIDTH = 90
FENCE = re.compile(r"^\s*(```|~~~)")
# List marker, quote, or one of the reply-format prefix emoji: continuation lines hang under it.
LEAD = re.compile(r"^(\s*(?:[-*+]|\d+[.)]|>|[\U0001F7E2\U0001F7E1\U0001F6D1\U0001F517\U0001F4BB\U0001F4CB])?\s*)")
STATE = Path(tempfile.gettempdir()) / "claude-reply-wrap"
# A space before a token that would start a Markdown block (list item, heading, quote)
# if it began a line. Wrapping there would turn the rest of the line into a new block.
BLOCK_START = re.compile(r"(?<=\S) (?=(?:[-*+]|\d+[.)]|#+|>)(?:\s|$))")
GLUE = "\x00"


def wrap_line(line):
    if len(line) <= WIDTH or line.lstrip().startswith("|") or len(line.split()) < 2:
        return [line]
    lead = LEAD.match(line).group(1)
    # Emoji take two terminal columns.
    indent = " " * sum(2 if ord(c) > 0xFFFF else 1 for c in lead)
    glued = lead + BLOCK_START.sub(GLUE, line[len(lead):])
    out = textwrap.wrap(glued, WIDTH, initial_indent="", subsequent_indent=indent,
                        break_long_words=False, break_on_hyphens=False)
    return [l.replace(GLUE, " ") for l in out] or [line]


def wrap(text, in_code):
    out = []
    for line in text.split("\n"):
        if FENCE.match(line):
            in_code = not in_code
            out.append(line)
        elif in_code:
            out.append(line)
        else:
            out.extend(wrap_line(line))
    return "\n".join(out), in_code


def main():
    event = json.load(sys.stdin)
    delta = event.get("delta") or ""
    mid = re.sub(r"[^A-Za-z0-9-]", "", str(event.get("message_id") or "none"))
    state = STATE / mid
    in_code = state.exists()
    shown, in_code = wrap(delta, in_code)
    if event.get("final"):
        state.unlink(missing_ok=True)
    elif in_code:
        STATE.mkdir(exist_ok=True)
        state.touch()
    else:
        state.unlink(missing_ok=True)
    if shown != delta:
        print(json.dumps({"hookSpecificOutput": {"hookEventName": "MessageDisplay", "displayContent": shown}}))


if __name__ == "__main__":
    try:
        main()
    except Exception as e:  # never break the display
        print(f"reply-wrap: {e}", file=sys.stderr)
        sys.exit(0)
