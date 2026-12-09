#!/bin/bash
# Watch pull requests and print one line each time one changes:
# merged, closed, conflict, CI failed, CI passed, or new commits.
# Exits when every watched PR is merged or closed.
#
# Usage: pr-watch.sh [-i seconds] owner/repo#123 [owner/repo#456 ...]
# Agents run it in the background (Claude Code: the Monitor tool), so each
# printed line wakes them to act: rebase, fix CI, or clean up after a merge.
set -uo pipefail

interval=300
if [ "${1:-}" = "-i" ]; then interval="${2:?usage: pr-watch.sh [-i seconds] owner/repo#n ...}"; shift 2; fi
[ $# -gt 0 ] || { echo "usage: pr-watch.sh [-i seconds] owner/repo#n ..." >&2; exit 2; }
command -v gh >/dev/null || { echo "pr-watch: gh is required" >&2; exit 2; }

# macOS ships bash 3.2 (no associative arrays): keep the last state per PR in files.
state_dir=$(mktemp -d)
trap 'rm -rf "$state_dir"' EXIT
key() { printf '%s' "$1" | tr '/#' '__'; }
last_of() { cat "$state_dir/$(key "$1")" 2>/dev/null; }
open=("$@")

state_of() {
  local repo="${1%#*}" num="${1##*#}"
  gh pr view "$num" -R "$repo" --json state,mergeable,headRefOid,statusCheckRollup --jq '
    def ci: [.statusCheckRollup[]? | (.conclusion // .state // "")] as $c
      | if ($c | any(. == "" or . == "PENDING" or . == "IN_PROGRESS" or . == "QUEUED" or . == "EXPECTED" or . == "WAITING")) then "ci-running"
        elif ($c | all(. == "SUCCESS" or . == "NEUTRAL" or . == "SKIPPED")) then "ci-passed"
        else "ci-failed" end;
    "\(.state) \(.mergeable) \(ci) \(.headRefOid[0:7])"' 2>/dev/null
}

while [ ${#open[@]} -gt 0 ]; do
  still=()
  for pr in "${open[@]}"; do
    now=$(state_of "$pr") || now=""
    if [ -z "$now" ]; then
      # A first poll that fails means a wrong reference or no access: say so and stop watching it.
      # A later failure is likely a network blip: keep watching.
      if [ -z "$(last_of "$pr")" ]; then echo "$pr ERROR: gh cannot read this PR (check the reference and gh auth)"
      else still+=("$pr"); fi
      continue
    fi
    prev=$(last_of "$pr")
    if [ "$now" != "$prev" ]; then
      read -r state mergeable ci sha <<<"$now"
      read -r _ old_mergeable old_ci old_sha <<<"${prev:-x x x x}"
      case "$state" in
        MERGED) echo "$pr MERGED: do the post-merge steps and clean up" ;;
        CLOSED) echo "$pr CLOSED without merge" ;;
        *)
          [ "$mergeable" = CONFLICTING ] && [ "$old_mergeable" != CONFLICTING ] && echo "$pr CONFLICT: rebase on the default branch"
          [ "$ci" = ci-failed ] && [ "$old_ci" != ci-failed ] && echo "$pr CI FAILED at $sha"
          [ "$ci" = ci-passed ] && [ "$mergeable" = MERGEABLE ] && { [ "$old_ci" != ci-passed ] || [ "$old_mergeable" != MERGEABLE ]; } && echo "$pr READY: CI passed, no conflict at $sha"
          [ -n "$prev" ] && [ "$sha" != "$old_sha" ] && echo "$pr NEW COMMIT $sha"
          ;;
      esac
      printf '%s' "$now" > "$state_dir/$(key "$pr")"
    fi
    case "$now" in MERGED*|CLOSED*) ;; *) still+=("$pr") ;; esac
  done
  open=("${still[@]+"${still[@]}"}")
  [ ${#open[@]} -gt 0 ] && sleep "$interval"
done
echo "pr-watch: nothing left to watch"
