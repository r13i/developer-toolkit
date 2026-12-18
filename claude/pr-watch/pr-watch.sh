#!/bin/bash
# Watch pull requests and print one line each time one changes:
# merged, closed, conflict, CI failed, CI passed, or new commits.
# Exits when every watched PR is merged or closed.
#
# Usage: pr-watch.sh [-i seconds] [--once] owner/repo#123 [owner/repo#456 ...]
# --once: exit after the first change. The first poll only sets the baseline
# (except merged, closed, or unreadable). Agents run it as a background command
# that wakes them once, act (rebase, fix CI, clean up after a merge), then start
# it again. Without --once it prints every change until all PRs are merged or closed.
set -uo pipefail

usage="usage: pr-watch.sh [-i seconds] [--once] owner/repo#n ..."
interval=300
once=0
while [ $# -gt 0 ]; do
  case "$1" in
    -i) interval="${2:?$usage}"; shift 2 ;;
    --once) once=1; shift ;;
    *) break ;;
  esac
done
[ $# -gt 0 ] || { echo "$usage" >&2; exit 2; }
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

# say: print an event. With --once, the first poll is the baseline, and the first
# printed event ends the watch.
first=1
said=0
say() {
  if [ "$once" = 1 ] && [ "$first" = 1 ] && [ "${2:-}" != always ]; then return; fi
  echo "$1"; said=1
}

while [ ${#open[@]} -gt 0 ]; do
  still=()
  for pr in "${open[@]}"; do
    now=$(state_of "$pr") || now=""
    if [ -z "$now" ]; then
      # A first poll that fails means a wrong reference or no access: say so and stop watching it.
      # A later failure is likely a network blip: keep watching.
      if [ -z "$(last_of "$pr")" ]; then say "$pr ERROR: gh cannot read this PR (check the reference and gh auth)" always
      else still+=("$pr"); fi
      continue
    fi
    prev=$(last_of "$pr")
    if [ "$now" != "$prev" ]; then
      read -r state mergeable ci sha <<<"$now"
      read -r _ old_mergeable old_ci old_sha <<<"${prev:-x x x x}"
      case "$state" in
        MERGED) say "$pr MERGED: do the post-merge steps and clean up" always ;;
        CLOSED) say "$pr CLOSED without merge" always ;;
        *)
          [ "$mergeable" = CONFLICTING ] && [ "$old_mergeable" != CONFLICTING ] && say "$pr CONFLICT: rebase on the default branch"
          [ "$ci" = ci-failed ] && [ "$old_ci" != ci-failed ] && say "$pr CI FAILED at $sha"
          [ "$ci" = ci-passed ] && [ "$mergeable" = MERGEABLE ] && { [ "$old_ci" != ci-passed ] || [ "$old_mergeable" != MERGEABLE ]; } && say "$pr READY: CI passed, no conflict at $sha"
          [ -n "$prev" ] && [ "$sha" != "$old_sha" ] && say "$pr NEW COMMIT $sha"
          ;;
      esac
      printf '%s' "$now" > "$state_dir/$(key "$pr")"
    fi
    case "$now" in MERGED*|CLOSED*) ;; *) still+=("$pr") ;; esac
  done
  open=("${still[@]+"${still[@]}"}")
  first=0
  [ "$once" = 1 ] && [ "$said" = 1 ] && exit 0
  [ ${#open[@]} -gt 0 ] && sleep "$interval"
done
echo "pr-watch: nothing left to watch"
