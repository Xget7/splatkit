#!/usr/bin/env bash
# Lints the repository's Swift with SwiftLint and the rules .swiftlint.yml keeps; a warning
# fails like an error.
#
#   scripts/lint-swift.sh                 every tracked Swift file: exit 1 on any finding
#   scripts/lint-swift.sh --fix           apply SwiftLint's corrections, then check
#   scripts/lint-swift.sh [--root DIR] [--fix] -- FILE...
#                                         the Swift of these files, read with the config
#                                         under DIR (default: the checkout)
#
# Needs the network on the first run.
set -euo pipefail

checkout="$(cd "$(dirname "$0")/.." && pwd -P)"
# shellcheck source=scripts/lint-tools.sh
source "$checkout/scripts/lint-tools.sh"

root="$checkout"
fix=0
files=()
listed=0
while (( $# )); do
  case "$1" in
    --fix) fix=1 ;;
    --root) root="$(cd "$2" && pwd -P)"; shift ;;
    --)
      shift
      for file in "$@"; do
        case "$file" in *.swift) files+=("$file") ;; esac
      done
      listed=1
      break ;;
    *) echo "usage: $0 [--fix] [--root DIR] [-- FILE...]" >&2; exit 2 ;;
  esac
  shift
done
cd "$root"
if (( ! listed )); then
  while IFS= read -r file; do files+=("$file"); done < <(git -C "$checkout" ls-files '*.swift')
fi
# Given files without Swift leave nothing to check, and no tool to fetch.
(( listed && ${#files[@]} == 0 )) && exit 0

swiftlint="$(lint_tool swiftlint)" || exit 2
config=(--config "$root/.swiftlint.yml" --force-exclude --quiet)
if (( fix )); then
  "$swiftlint" lint --fix "${config[@]}" "${files[@]}"
fi
echo "SwiftLint"
# SwiftLint prints resolved absolute paths; these read from the root.
if ! "$swiftlint" lint --strict "${config[@]}" "${files[@]}" | sed "s|^$root/||"; then
  (( fix )) || echo "Swift lint found problems; scripts/lint-swift.sh --fix applies SwiftLint's corrections"
  exit 1
fi
echo "clean"
