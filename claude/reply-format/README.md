# Reply format hooks

Keep agent replies short and signal only: every open action visible, no noise,
a `Close:` line that matches the todo list. The rule text lives in the global
agent rules (section 0); these hooks enforce it.

| Hook | Agent | Event | What it does |
|---|---|---|---|
| `reply-check.py` | Claude Code, Codex | `Stop` | Blocks a reply with noise phrases, a link line without 🔗, no `Close:` line, `Close: yes` while todos or background work are open, no Yes/No first when the owner asked "yes or no", work reported merged or live without a smoke test, or more than 20 lines. The agent rewrites once. |
| `reply-check.py --width` | Codex | `Stop` | Same, plus lines over 90 characters. |
| `reply-wrap.py` | Claude Code | `MessageDisplay` | Wraps text at 90 columns on screen, hanging indent under list markers and prefix emoji. Display only; the transcript keeps the original. |

- Blocks at most once per turn (`stop_hook_active`). Its own errors never stop the agent.
- A block costs one short extra model turn. The long reply stays on screen above the rewrite.
- Codex has no `MessageDisplay` event, so it checks width instead.

## Install

```bash
ln -sf ~/playground/developer-toolkit/claude/reply-format/reply-check.py ~/.claude/hooks/reply-check.py
ln -sf ~/playground/developer-toolkit/claude/reply-format/reply-wrap.py ~/.claude/hooks/reply-wrap.py
```

Claude Code `~/.claude/settings.json`:

```json
"Stop": [{"hooks": [{"type": "command", "command": "python3 ~/.claude/hooks/reply-check.py", "timeout": 10}]}],
"MessageDisplay": [{"hooks": [{"type": "command", "command": "python3 ~/.claude/hooks/reply-wrap.py", "timeout": 5}]}]
```

Codex `~/.codex/hooks.json`:

```json
"Stop": [{"hooks": [{"type": "command", "command": "python3 '/Users/<you>/.claude/hooks/reply-check.py' --width", "timeout": 10}]}]
```

## Test

```bash
bash claude/reply-format/test.sh
```
