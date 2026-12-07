# Claude Code terminal title

Keeps the terminal title on the main task of each Claude Code session, in Herdr, iTerm2, or any terminal.

## How it works

- Before each prompt, the `UserPromptSubmit` hook (`title-hook.sh`) tells Claude the current title and the command to change it.
- Claude runs `set-title.sh "Task title"` when the title does not match the session's main task.
- `set-title.sh` picks the right method:
  1. Herdr: renames the workspace (`herdr workspace rename`).
  2. Any terminal with a reachable `/dev/tty`: sends the standard title escape sequence.
  3. iTerm2 without `/dev/tty` (the shell Claude's tools use): renames the session with AppleScript, matched by `ITERM_SESSION_ID`.
- The last title is saved per terminal in `~/.local/state/claude-title/`, so the hook can show it where the terminal cannot be asked.
- The hook never blocks a prompt. If anything fails, it prints nothing.

## Install on a machine

Needs `jq` (`brew install jq`).

```bash
git clone https://github.com/r13i/developer-toolkit.git ~/playground/developer-toolkit
cd ~/playground/developer-toolkit/claude/terminal-title
./install.sh
```

The installer:

- links `set-title.sh` and `title-hook.sh` into `~/.claude/hooks/`, so `git pull` updates them;
- adds the hook to `~/.claude/settings.json` and keeps every other setting (backup: `settings.json.bak`);
- can run again safely: it replaces its own entry instead of adding a second one.

Open `/hooks` once in a running session, or start a new one, to load the hook.

## Use by hand

```bash
~/.claude/hooks/set-title.sh "Fix login redirect"
~/.claude/hooks/set-title.sh --get
```

## Test

```bash
./test.sh
```
