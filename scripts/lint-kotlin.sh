#!/usr/bin/env bash
# Lints the repository's Kotlin: ktlint for the formatting .editorconfig sets (the Android
# Kotlin style), detekt for the smells detekt.yml keeps, and Android Lint on the SDK and the
# dev app.
#
#   scripts/lint-kotlin.sh                    check all three: exit 1 on any finding
#   scripts/lint-kotlin.sh --fix              rewrite what ktlint can fix, then check
#   scripts/lint-kotlin.sh --no-android-lint  ktlint and detekt only: no Gradle, seconds
#   scripts/lint-kotlin.sh [--root DIR] [--fix] -- FILE...
#                                             ktlint and detekt on these files only, read
#                                             with the configs under DIR (default: the checkout)
#
# Needs Java 17, the Android SDK for Android Lint, and the network on the first run.
set -euo pipefail

checkout="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=lint-tools.sh
source "$checkout/scripts/lint-tools.sh"

root="$checkout"
fix=0
android_lint=1
files=()
while (( $# )); do
  case "$1" in
    --fix) fix=1 ;;
    --no-android-lint) android_lint=0 ;;
    --root) root="$(cd "$2" && pwd)"; shift ;;
    --) shift; files=("$@"); android_lint=0; break ;;
    *) echo "usage: $0 [--fix] [--no-android-lint] [--root DIR] [-- FILE...]" >&2; exit 2 ;;
  esac
  shift
done
cd "$root"
if (( ${#files[@]} == 0 )); then
  while IFS= read -r file; do files+=("$file"); done < <(git -C "$checkout" ls-files '*.kt' '*.kts')
fi

ktlint="$(lint_tool ktlint)" || exit 2
detekt="$(lint_tool detekt)" || exit 2
failed=0

echo "ktlint"
if (( fix )); then
  java -jar "$ktlint" --format --relative "${files[@]}" || failed=1
else
  java -jar "$ktlint" --relative "${files[@]}" || failed=1
fi

sources=()
for file in "${files[@]}"; do [[ "$file" == *.kt ]] && sources+=("$file"); done
if (( ${#sources[@]} )); then
  echo "detekt"
  input="$(IFS=,; echo "${sources[*]}")"
  java -jar "$detekt" --input "$input" --config "$root/detekt.yml" --build-upon-default-config \
    || failed=1
fi

if (( android_lint )); then
  echo "Android Lint"
  (cd "$checkout/apps/android-dev" && ./gradlew -q :splatkit:lintRelease :app:lintRelease) \
    || failed=1
fi

if (( failed )); then
  (( fix )) || echo "Kotlin lint found problems; scripts/lint-kotlin.sh --fix applies ktlint's fixes"
  exit 1
fi
echo "clean"
