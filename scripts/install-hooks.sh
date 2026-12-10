#!/usr/bin/env bash
# Points git at the hooks in .githooks, for this checkout and its worktrees: pre-commit lints
# what a commit stages, pre-push runs the lint suites of the languages a push changes.
set -euo pipefail

cd "$(dirname "$0")/.."
git config core.hooksPath .githooks
echo "git runs the hooks in .githooks: pre-commit and pre-push"
