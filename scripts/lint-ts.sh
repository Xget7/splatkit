#!/usr/bin/env bash
# Lints the React Native package and example with the ESLint and Prettier configs each keeps.
# tsc builds the package first, as the lint-ts workflow does: it type-checks the package, and
# the example's type-aware rules read the declarations it emits.
#
#   scripts/lint-ts.sh                      both packages: exit 1 on any finding
#   scripts/lint-ts.sh --fix                apply Prettier's and ESLint's fixes, then check
#   scripts/lint-ts.sh --staged -- FILE...  the staged content of those of these files the
#                                           two packages hold
#
# Needs each package's node_modules: npm ci in its directory.
set -euo pipefail

checkout="$(cd "$(dirname "$0")/.." && pwd)"
package=packages/react-native-splatkit
example=apps/react-native
fix=0
staged=0
files=()
while (( $# )); do
  case "$1" in
    --fix) fix=1 ;;
    --staged) staged=1 ;;
    --) shift; files=("$@"); break ;;
    *) echo "usage: $0 [--fix] | --staged -- FILE..." >&2; exit 2 ;;
  esac
  shift
done
cd "$checkout"

need_modules() {  # dir
  [[ -x "$1/node_modules/.bin/eslint" ]] && return
  echo "TypeScript lint needs $1/node_modules: run npm ci in $1" >&2
  exit 2
}

build_package() {
  need_modules "$package"
  echo "tsc $package"
  (cd "$package" && node_modules/.bin/tsc)
}

failed=0
report() {
  if (( failed )); then
    (( fix )) || echo "TypeScript lint found problems; scripts/lint-ts.sh --fix applies the fixes it can"
    exit 1
  fi
  echo "clean"
}

if (( ! staged )); then
  need_modules "$package"
  need_modules "$example"
  build_package || failed=1
  for dir in "$package" "$example"; do
    echo "ESLint and Prettier $dir"
    if (( fix )); then
      (cd "$dir" && npm run --silent lint:fix) || failed=1
    fi
    (cd "$dir" && npm run --silent lint) || failed=1
  done
  report
  exit 0
fi

# A file whose working copy matches the index lints in place, with the others of its package
# in one run; a partly staged file lints its staged content through stdin.
checked=0
for dir in "$package" "$example"; do
  whole=()
  partial=()
  for file in ${files[@]+"${files[@]}"}; do
    [[ "$file" == "$dir/"* ]] || continue
    case "$file" in *.js | *.jsx | *.cjs | *.mjs | *.ts | *.tsx | *.json | *.yml | *.yaml) ;;
      *) continue ;;
    esac
    if git diff --quiet -- "$file"; then
      whole+=("${file#"$dir"/}")
    else
      partial+=("${file#"$dir"/}")
    fi
  done
  (( ${#whole[@]} + ${#partial[@]} )) || continue
  checked=1
  need_modules "$dir"
  if [[ "$dir" == "$example" ]]; then build_package || failed=1; fi
  echo "ESLint and Prettier $dir"
  scripts=()
  for file in ${whole[@]+"${whole[@]}"}; do
    case "$file" in *.json | *.yml | *.yaml) ;; *) scripts+=("$file") ;; esac
  done
  if (( ${#scripts[@]} )); then
    (cd "$dir" && node_modules/.bin/eslint --no-warn-ignored "${scripts[@]}") || failed=1
  fi
  if (( ${#whole[@]} )); then
    (cd "$dir" && node_modules/.bin/prettier --check --log-level warn "${whole[@]}") || failed=1
  fi
  for file in ${partial[@]+"${partial[@]}"}; do
    case "$file" in
      *.json | *.yml | *.yaml) ;;
      *)
        git show ":$dir/$file" |
          (cd "$dir" && node_modules/.bin/eslint --no-warn-ignored --stdin \
            --stdin-filename "$file") || failed=1 ;;
    esac
    if ! git show ":$dir/$file" |
      (cd "$dir" && node_modules/.bin/prettier --stdin-filepath "$file") |
      cmp -s - <(git show ":$dir/$file"); then
      echo "$dir/$file: Prettier would reformat the staged content"
      failed=1
    fi
  done
done
(( checked )) || exit 0
report
