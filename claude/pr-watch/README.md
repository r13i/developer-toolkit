# pr-watch

Watches pull requests and prints one line when one changes, so an agent can act without the owner asking "merged, next?".

```bash
pr-watch hail-hq/hail#650 r13i/hail-website#637
```

| Line | What the agent does |
|---|---|
| `MERGED` | Post-merge steps and cleanup |
| `CONFLICT` | Rebase on the default branch, push |
| `CI FAILED` | Read the failing check, fix or explain |
| `READY` | Tell the owner it can be merged |
| `NEW COMMIT` | Someone pushed: re-check review status |
| `CLOSED` | Clean up, keep the branch |
| `ERROR` | Fix the PR reference or `gh auth`; the PR is no longer watched |

- Polls every 300 s (`-i <seconds>` to change). Each poll is one `gh pr view` per open PR: about 12 API calls per PR per hour, far under GitHub's 5,000/hour limit. No cost.
- Exits when every PR is merged or closed.
- Claude Code: start it with the Monitor tool, so each line wakes the session. Codex: run it as a background command.
- Runs only while that session is open. It does not survive a closed terminal.
- Works with macOS bash 3.2.

## Install

```bash
ln -sf ~/playground/developer-toolkit/claude/pr-watch/pr-watch.sh \
  ~/.local/bin/pr-watch
```
