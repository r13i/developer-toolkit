# pr-watch

Watches pull requests and prints one line when one changes, so an agent can act without the owner asking "merged, next?".

```bash
pr-watch --once hail-hq/hail#650 r13i/hail-website#637
```

| Line | What the agent does |
|---|---|
| `MERGED` | Post-merge steps and cleanup |
| `CONFLICT` | Rebase on the default branch, push |
| `CI FAILED` | Read the failing check, fix or explain |
| `READY` | Tell the owner it can be merged |
| `NEW COMMIT` | Someone pushed: re-check review status |
| `CLOSED` | Clean up, keep the branch |
| `ERROR` | Fix the PR reference or `gh auth` (one retry first). With `--once` the watch exits; otherwise that PR is dropped |

- Polls every 300 s (`-i <seconds>` to change). Each poll is one `gh pr view` per open PR: about 12 API calls per PR per hour, far under GitHub's 5,000/hour limit. No cost.
- Exits when every PR is merged or closed.
- Agents: `pr-watch --once [--ack <sha>] <PRs>` as a background command (Claude Code: Bash `run_in_background`). It exits on the first event and wakes the session once; the agent acts, then starts it again. It saves each PR's last state, so a change that came while it was down is still reported. For a PR it has never seen, it reports only what needs action (merged, closed, conflict, CI failed). Pass `--ack <sha>` (short or full) for a CI failure or conflict at that commit you already know about (for example a check that fails on every PR, or a conflict that waits on another merge), so the restart does not wake you again. Monitor is not used: it expires every 30 minutes and wakes the agent for nothing.
- Runs only while that session is open. It does not survive a closed terminal.
- Works with macOS bash 3.2.

## Install

```bash
ln -sf ~/playground/developer-toolkit/claude/pr-watch/pr-watch.sh \
  ~/.local/bin/pr-watch
```
