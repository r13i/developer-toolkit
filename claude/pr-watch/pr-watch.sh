#!/bin/bash
# Watch pull requests and print one line each time one changes:
# merged, closed, conflict, CI failed, CI passed, or new commits.
# Exits when every watched PR is merged or closed.
#
# Usage: pr-watch.sh [-i seconds] [--once [--ack sha,...]] owner/repo#123 [owner/repo#456 ...]
# --once: exit after the first event. Agents run it as a background command that
# wakes them once, act (rebase, fix CI, clean up after a merge), then start it again.
# For a PR it has no saved state for, it reports only what needs action: merged, closed,
# conflict, and CI failed (except at a sha passed with --ack: a conflict or failure
# the agent already knows about and waits on). An unreadable PR prints ERROR (after one retry).
# Without --once it prints every change until all PRs are merged or closed.
set -uo pipefail

usage="usage: pr-watch.sh [-i seconds] [--once [--ack sha,...]] owner/repo#n ..."
interval=300
once=0
ack=","
while [ $# -gt 0 ]; do
  case "$1" in
    -i) interval="${2:?$usage}"; shift 2 ;;
    --once) once=1; shift ;;
    --ack) ack=",${2:?$usage},"; shift 2 ;;
    *) break ;;
  esac
done
[ $# -gt 0 ] || { echo "$usage" >&2; exit 2; }
command -v gh >/dev/null || { echo "pr-watch: gh is required" >&2; exit 2; }

# macOS ships bash 3.2 (no associative arrays): keep the last state per PR in files.
# With --once the state survives restarts, so a change that came while the watch
# was down (a PR turned READY) is still reported. One session watches a given PR.
if [ "$once" = 1 ]; then
  # Private per-user folder: never a shared temp dir, never a symlink.
  state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/pr-watch"
  mkdir -p -m 700 "$state_dir" 2>/dev/null
  if [ -L "$state_dir" ] || [ ! -d "$state_dir" ] || [ ! -O "$state_dir" ]; then
    echo "pr-watch: unsafe state folder $state_dir" >&2; exit 2
  fi
  umask 077
else
  state_dir=$(mktemp -d); trap 'rm -rf "$state_dir"' EXIT
fi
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

# say: print an event. With --once, the first printed event ends the watch, events marked
# "acked" (a conflict or CI failure at a sha passed with --ack) are never printed, and for
# a PR with no saved state only events marked "act" (still need action) are printed.
said=0
fresh=1
# ack_kind sha: "acked" when an --ack entry and the 7-char sha share a prefix (short or full sha), else "act".
ack_kind() {
  local a IFS=,
  for a in $ack; do
    [ -n "$a" ] || continue
    case "$1" in "$a"*) echo acked; return ;; esac
    case "$a" in "$1"*) echo acked; return ;; esac
  done
  echo act
}
say() {
  if [ "$once" = 1 ] && [ "${2:-}" = acked ]; then return; fi
  if [ "$once" = 1 ] && [ "$fresh" = 1 ] && [ "${2:-}" != act ]; then return; fi
  echo "$1"; said=1
}

while [ ${#open[@]} -gt 0 ]; do
  still=()
  for pr in "${open[@]}"; do
    now=$(state_of "$pr") || now=""
    # Retry a first-poll failure once, so a network blip does not drop a valid PR.
    if [ -z "$now" ] && [ -z "$(last_of "$pr")" ]; then sleep 10; now=$(state_of "$pr") || now=""; fi
    if [ -z "$now" ]; then
      # A first poll that fails means a wrong reference or no access: say so and stop watching it.
      # A later failure is likely a network blip: keep watching.
      if [ -z "$(last_of "$pr")" ]; then say "$pr ERROR: gh cannot read this PR (check the reference and gh auth)" act
      else still+=("$pr"); fi
      continue
    fi
    prev=$(last_of "$pr")
    fresh=0; [ -z "$prev" ] && fresh=1
    if [ "$now" != "$prev" ]; then
      read -r state mergeable ci sha <<<"$now"
      read -r _ old_mergeable old_ci old_sha <<<"${prev:-x x x x}"
      case "$state" in
        MERGED) say "$pr MERGED: do the post-merge steps and clean up" act ;;
        CLOSED) say "$pr CLOSED without merge" act ;;
        *)
          if [ "$mergeable" = CONFLICTING ] && [ "$old_mergeable" != CONFLICTING ]; then
            say "$pr CONFLICT at $sha: rebase on the default branch" "$(ack_kind "$sha")"
          fi
          if [ "$ci" = ci-failed ] && [ "$old_ci" != ci-failed ]; then
            say "$pr CI FAILED at $sha" "$(ack_kind "$sha")"
          fi
          [ "$ci" = ci-passed ] && [ "$mergeable" = MERGEABLE ] && { [ "$old_ci" != ci-passed ] || [ "$old_mergeable" != MERGEABLE ]; } && say "$pr READY: CI passed, no conflict at $sha"
          [ -n "$prev" ] && [ "$sha" != "$old_sha" ] && say "$pr NEW COMMIT $sha"
          ;;
      esac
      # Write to a temp file, then move: a planted symlink is replaced, never followed.
      tmp=$(mktemp "$state_dir/.tmp.XXXXXX") && printf '%s' "$now" > "$tmp" && mv -f "$tmp" "$state_dir/$(key "$pr")"
    fi
    case "$now" in MERGED*|CLOSED*) [ "$once" = 1 ] && rm -f "$state_dir/$(key "$pr")" ;; *) still+=("$pr") ;; esac
  done
  open=("${still[@]+"${still[@]}"}")
  [ "$once" = 1 ] && [ "$said" = 1 ] && exit 0
  [ ${#open[@]} -gt 0 ] && sleep "$interval"
done
echo "pr-watch: nothing left to watch"
