#!/usr/bin/env bash
# Rerun the failed jobs of a workflow run that failed only because a job got no runner or lost
# contact with it. retry.yml calls it with RUN_ID for every completed run.
#
# A job that never started is cancelled and annotated "The job was not acquired by Runner of type
# hosted"; one that lost its runner says it "lost communication with the server". A run cancelled
# to supersede it says "Canceling since a higher priority waiting request", and a job that failed
# in a step carries its own error. Only the first two kinds are rerun, and only while the run has
# had fewer than RETRY_RUN_ATTEMPTS attempts, so a code failure or a shortage that outlasts the
# attempts leaves the run failed for the release and mirror gates to refuse.
set -euo pipefail

: "${GITHUB_REPOSITORY:?}" "${RUN_ID:?}"
attempts=${RETRY_RUN_ATTEMPTS:-3}
no_runner='not acquired by Runner|lost communication with the server'
superseded='Canceling since a higher priority waiting request'

attempt=$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$RUN_ID" --jq .run_attempt)
if (( attempt >= attempts )); then
  echo "Attempt $attempt of $attempts; leaving the run as it concluded."
  exit 0
fi

rerun=0
failed=0
for job in $(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$RUN_ID/jobs?per_page=100" --jq \
  '.jobs[] | select(.conclusion == "failure" or .conclusion == "cancelled") | .id'); do
  # A job without annotations answers an error, which is the same as having none.
  notes=$(gh api "repos/$GITHUB_REPOSITORY/check-runs/$job/annotations" --jq '.[].message' \
    2>/dev/null || true)
  if grep -Eq "$superseded" <<<"$notes"; then
    continue
  fi
  if grep -Eq "$no_runner" <<<"$notes"; then
    rerun=$((rerun + 1))
  else
    failed=$((failed + 1))
  fi
done

if (( rerun == 0 || failed > 0 )); then
  echo "$rerun job(s) lacked a runner and $failed failed otherwise; not rerunning."
  exit 0
fi

gh api --method POST "repos/$GITHUB_REPOSITORY/actions/runs/$RUN_ID/rerun-failed-jobs"
echo "Reran the $rerun job(s) that lacked a runner, as attempt $((attempt + 1)) of $attempts."
