#!/usr/bin/env bash
# Prints version=<coordinate> and new=true|false for release.yml's GITHUB_OUTPUT.
#
#   scripts/android-release-state.sh <event name> [<sha main pointed at before the push>]
#
# A push can carry several commits (a merged stack), so the version is compared with the
# commit before the push; HEAD's parent may already carry the bump.
set -euo pipefail
event="$1"
before="${2:-}"
gradle=packages/splatkit-android/build.gradle.kts
# GitHub's `before` for a push that created the branch.
no_commit=0000000000000000000000000000000000000000

coordinates() {
  git show "$1:$gradle" 2>/dev/null \
    | sed -n 's/.*coordinates(.*"splatkit-android", "\([^"]*\)").*/\1/p'
}

version=$(coordinates HEAD)
test -n "$version"
if [ "$event" = workflow_dispatch ]; then
  printf 'version=%s\nnew=true\n' "$version"
  exit 0
fi
if [ "${before:-$no_commit}" = "$no_commit" ]; then
  before=HEAD^
elif ! git cat-file -e "$before^{commit}" 2>/dev/null; then
  git fetch --quiet --no-tags --depth=1 origin "$before"
fi
# Publishing cannot be undone, so a version that cannot be read stops the release.
previous=$(coordinates "$before") || previous=""
if [ -z "$previous" ]; then
  echo "::error::cannot read the splatkit-android version at $before" >&2
  exit 1
fi
echo "version=$version"
if [ "$version" = "$previous" ]; then
  echo "new=false"
  echo "splatkit-android stays at $version; nothing to release." >&2
else
  echo "new=true"
fi
