#!/usr/bin/env bash
# Lints the repository's Kotlin: ktlint for the formatting .editorconfig sets (the Android
# Kotlin style), detekt for the smells detekt.yml keeps, and Android Lint on the SDK and the
# dev app.
#
#   scripts/lint-kotlin.sh                    check all three: exit 1 on any finding
#   scripts/lint-kotlin.sh --fix              rewrite what ktlint can fix, then check
#   scripts/lint-kotlin.sh --no-android-lint  ktlint and detekt only: no Gradle, seconds
#   scripts/lint-kotlin.sh [--root DIR] [--fix] -- FILE...
#                                             ktlint and detekt on the Kotlin of these files,
#                                             read with the configs under DIR (default: the
#                                             checkout)
#
# Needs Java 17, the Android SDK for Android Lint, and the network on the first run.
set -euo pipefail

checkout="$(cd "$(dirname "$0")/.." && pwd -P)"
# shellcheck source=scripts/lint-tools.sh
source "$checkout/scripts/lint-tools.sh"

root="$checkout"
fix=0
android_lint=1
files=()
listed=0
while (( $# )); do
  case "$1" in
    --fix) fix=1 ;;
    --no-android-lint) android_lint=0 ;;
    --root) root="$(cd "$2" && pwd -P)"; shift ;;
    --)
      shift
      for file in "$@"; do
        case "$file" in *.kt | *.kts) files+=("$file") ;; esac
      done
      listed=1
      android_lint=0
      break ;;
    *) echo "usage: $0 [--fix] [--no-android-lint] [--root DIR] [-- FILE...]" >&2; exit 2 ;;
  esac
  shift
done
cd "$root"
if (( ! listed )); then
  while IFS= read -r file; do files+=("$file"); done < <(git -C "$checkout" ls-files '*.kt' '*.kts')
fi
# Given files without Kotlin leave nothing to check, and no tool to fetch.
(( listed && ${#files[@]} == 0 )) && exit 0

if ! command -v java >/dev/null; then
  echo "Kotlin lint needs Java 17: install a JDK (brew install --cask temurin@17)" >&2
  exit 2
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
  # detekt prints resolved absolute paths; these read from the root.
  java -jar "$detekt" --input "$input" --config "$root/detekt.yml" --build-upon-default-config |
    sed "s|^$root/||" || failed=1
fi

if (( android_lint )); then
  echo "Android Lint"
  if [[ -z "${ANDROID_HOME:-}" && ! -f "$checkout/apps/android-dev/local.properties" ]]; then
    for sdk in "$HOME/Library/Android/sdk" "$HOME/Android/Sdk"; do
      [[ -d "$sdk" ]] && export ANDROID_HOME="$sdk" && break
    done
  fi
  if [[ -z "${ANDROID_HOME:-}" && ! -f "$checkout/apps/android-dev/local.properties" ]]; then
    echo "Android Lint needs the Android SDK: set ANDROID_HOME" >&2
    exit 2
  fi
  started="$lint_tools_dir/android-lint.started"
  mkdir -p "$lint_tools_dir" && : >"$started"
  if ! (cd "$checkout/apps/android-dev" &&
    ./gradlew -q --continue :splatkit:lintRelease :app:lintRelease); then
    failed=1
    # Gradle's failure message shows only the first finding of each module.
    for module in packages/splatkit-android apps/android-dev/app; do
      report="$checkout/$module/build/reports/lint-results-release.txt"
      [[ "$report" -nt "$started" ]] && cat "$report"
    done
  fi
fi

if (( failed )); then
  (( fix )) || echo "Kotlin lint found problems; scripts/lint-kotlin.sh --fix applies ktlint's fixes"
  exit 1
fi
echo "clean"
