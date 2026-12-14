#!/usr/bin/env bash
# Block until every workflow named in WAIT_WORKFLOWS has a successful run for WAIT_SHA,
# which defaults to GITHUB_SHA.
#
# release.yml and mirror.yml publish from a push to main, in parallel with the test
# workflows, so without this gate a commit that breaks a test still reaches Maven Central
# and both public mirrors. The test workflows already run for the same commit; this waits
# on their results instead of repeating them. A run that failed is given WAIT_RERUN_SECONDS
# for retry.yml to rerun it, which a job that got no runner needs, before the gate fails on it.
set -euo pipefail
: "${GITHUB_REPOSITORY:?}" "${WAIT_WORKFLOWS:?}"
sha="${WAIT_SHA:-${GITHUB_SHA:?}}"

deadline=$(( SECONDS + ${WAIT_TIMEOUT_SECONDS:-2400} ))
# A run that does not exist yet returns an empty result, not an API error. Repeated API
# errors mean the token or the workflow name is wrong, so fail rather than hang.
api_errors=0
rerun_grace=${WAIT_RERUN_SECONDS:-120}
read -ra workflows <<<"$WAIT_WORKFLOWS"
# The attempt each workflow last concluded on, and when this wait first saw that conclusion.
failed_attempt=()
failed_at=()
while :; do
  pending=""
  for index in "${!workflows[@]}"; do
    workflow=${workflows[$index]}
    line=$(gh api \
      "repos/$GITHUB_REPOSITORY/actions/workflows/$workflow/runs?head_sha=$sha&per_page=1" \
      --jq '.workflow_runs[0] // {} | \
        "\(.status // "missing") \(.conclusion // "") \(.run_attempt // "")"' \
      2>/dev/null || echo "unknown ")
    status=${line%% *}
    rest=${line#* }
    conclusion=${rest% *}
    attempt=${rest##* }
    case "$status $conclusion" in
      "completed success") ;;
      completed\ *)
        # retry.yml reruns a run whose job got no runner, which replaces the attempt, so each
        # attempt gets its grace to be taken up again before the gate fails on its conclusion.
        if [ "${failed_attempt[$index]:-0}" != "$attempt" ]; then
          failed_attempt[index]=$attempt
          failed_at[index]=$SECONDS
        fi
        if (( SECONDS - ${failed_at[$index]:-0} < rerun_grace )); then
          pending="$pending $workflow($conclusion, awaiting a rerun)"
        else
          echo "::error::$workflow concluded $conclusion on $sha"
          exit 1
        fi ;;
      unknown\ *)
        api_errors=$(( api_errors + 1 ))
        if [ "$api_errors" -ge 8 ]; then
          echo "::error::cannot read workflow runs; check the token's actions:read permission and the workflow names."
          exit 1
        fi
        pending="$pending $workflow(unreadable)" ;;
      *) pending="$pending $workflow($status)" ;;
    esac
  done
  if [ -z "$pending" ]; then
    echo "All required workflows succeeded on $sha."
    exit 0
  fi
  if [ "$SECONDS" -ge "$deadline" ]; then
    echo "::error::timed out waiting for:$pending"
    exit 1
  fi
  echo "waiting for:$pending"
  sleep 15
done
