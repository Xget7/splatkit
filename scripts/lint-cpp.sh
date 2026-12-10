#!/usr/bin/env bash
# Formats and lints every C++ source of the repository with the clang tools the NDK
# ships, so the machine that builds the library is the machine that lints it. It also
# links the Android device tests, which nothing else builds in CI.
#
#   scripts/lint-cpp.sh          check: exit 1 on a formatting or clang-tidy finding; skips
#                                each unit build/lint/tidy-cache records as clean
#   scripts/lint-cpp.sh --fix    rewrite the formatting and apply clang-tidy's fixes
#   scripts/lint-cpp.sh --format-only [--fix]
#                                only the clang-format step: no CMake, no network, seconds
#   scripts/lint-cpp.sh [--root DIR] [--fix] -- FILE...
#                                clang-format on those of these files it owns, read with the
#                                .clang-format under DIR (default: the checkout)
#
# Needs the NDK in ANDROID_NDK_HOME, or under ANDROID_HOME/ndk, or in the default SDK
# location; CMake, and the network on the first run (FetchContent).
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
format_root="$root"
fix=0
format_only=0
files=()
listed=0
while (( $# )); do
  case "$1" in
    --fix) fix=1 ;;
    --format-only) format_only=1 ;;
    --root) format_root="$(cd "$2" && pwd)"; shift ;;
    --) shift; files=("$@"); listed=1; format_only=1; break ;;
    *) echo "usage: $0 [--fix] [--format-only] [--root DIR] [-- FILE...]" >&2; exit 2 ;;
  esac
  shift
done

# What clang-format owns, relative to the checkout. The iOS and React Native iOS sources
# are Objective-C++: clang-format handles them, the NDK's clang-tidy cannot parse them
# against an Apple SDK, so they are formatted here and built, with warnings as errors, by
# scripts/build-ios.sh and the React Native example.
format_dirs=(
  packages/splat-core/{include,src,tests,tools}
  packages/splatkit-engine/{include,src,tests}
  packages/splatkit-android/src/main/cpp packages/splatkit-android/tests
  packages/splatkit-ios/Sources/SplatKitCore packages/splatkit-ios/tests
  packages/react-native-splatkit/ios
)

# Every owned file in the checkout, or those of FILE... that it owns.
format_files() {
  local dir file dirs=()
  if (( listed )); then
    for file in ${files[@]+"${files[@]}"}; do
      case "$file" in *.cpp | *.h | *.mm) ;; *) continue ;; esac
      for dir in "${format_dirs[@]}"; do
        if [[ "$file" == "$dir/"* ]]; then echo "$file"; break; fi
      done
    done
    return
  fi
  # The Android export ships without the React Native package.
  for dir in "${format_dirs[@]}"; do [[ -d "$root/$dir" ]] && dirs+=("$dir"); done
  (cd "$root" && find "${dirs[@]}" -type f \( -name '*.cpp' -o -name '*.h' -o -name '*.mm' \)) |
    sort
}

formatted=()
while IFS= read -r file; do formatted+=("$file"); done < <(format_files)
# Given files that hold no owned one leave nothing to check, and no NDK to find.
(( listed && ${#formatted[@]} == 0 )) && exit 0

format() {  # clang-format arguments
  (( ${#formatted[@]} )) || return 0
  (cd "$format_root" && "$clang_format" "$@" "${formatted[@]}")
}

ndk_version="27.1.12297006"
find_ndk() {
  if [[ -n "${ANDROID_NDK_HOME:-}" ]]; then echo "$ANDROID_NDK_HOME"; return; fi
  for sdk in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}" "$HOME/Library/Android/sdk" "$HOME/Android/Sdk"; do
    [[ -n "$sdk" && -d "$sdk/ndk/$ndk_version" ]] && { echo "$sdk/ndk/$ndk_version"; return; }
  done
  echo "NDK $ndk_version not found; set ANDROID_NDK_HOME" >&2
  exit 2
}
ndk="$(find_ndk)"
case "$(uname -s)" in
  Darwin) host=darwin-x86_64 ;;
  Linux) host=linux-x86_64 ;;
  *) echo "unsupported host" >&2; exit 2 ;;
esac
bin="$ndk/toolchains/llvm/prebuilt/$host/bin"
clang_format="$bin/clang-format"
clang_tidy="$bin/clang-tidy"

core="$root/packages/splat-core"
engine="$root/packages/splatkit-engine"
android="$root/packages/splatkit-android/src/main/cpp"
android_tests="$root/packages/splatkit-android/tests"
build="$root/build/lint"

echo "clang-format"
if (( fix )); then
  format -i
elif ! format --dry-run --Werror; then
  echo "clang-format found problems; scripts/lint-cpp.sh --format-only --fix rewrites them"
  exit 1
fi
if (( format_only )); then
  echo "clean"
  exit 0
fi

# Both compile databases target Android, tests and tools included: the NDK's clang-tidy
# then parses everything against the NDK's own libc++, whatever the host's SDK ships.
toolchain=(
  -DCMAKE_EXPORT_COMPILE_COMMANDS=ON
  -DCMAKE_TOOLCHAIN_FILE="$ndk/build/cmake/android.toolchain.cmake"
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-29 -DANDROID_STL=c++_static
)
echo "configure splat-core"
cmake -S "$core" -B "$build/core" "${toolchain[@]}" \
  -DSPLAT_CORE_BUILD_TESTS=ON -DSPLAT_CORE_BUILD_TOOLS=ON > /dev/null

echo "configure splatkit-engine"
cmake -S "$engine" -B "$build/engine" "${toolchain[@]}" \
  -DSPLATKIT_ENGINE_BUILD_TESTS=ON > /dev/null

echo "configure splatkit-android"
cmake -S "$android" -B "$build/android" "${toolchain[@]}" \
  -DSPLATKIT_ANDROID_BUILD_TESTS=ON > /dev/null
# The splat pipeline includes the generated shader headers.
cmake --build "$build/android" --target splatkit_shaders_generate > /dev/null
# Linking the device tests catches an undefined reference that clang-tidy, which only parses,
# would let through to a phone.
echo "link splatkit-android tests"
if ! tests_log="$(cmake --build "$build/android" --target splatkit_android_tests 2>&1)"; then
  printf '%s\n' "$tests_log" >&2
  exit 1
fi

# A check run skips each translation unit an identical earlier run found clean; CI keeps
# the cache between runs. Every hit refreshes its marker; markers idle that long are pruned.
tidy_cache="$build/tidy-cache"
tidy_cache_days=14
jobs="$(getconf _NPROCESSORS_ONLN)"
failed=0
tidy() {  # <package> <compile database dir> <source dirs...>
  local package="$1" db="$2"; shift 2
  if (( fix )); then
    echo "clang-tidy $package"
    find "$@" -name '*.cpp' | sort | xargs -P "$jobs" -n 4 \
      "$clang_tidy" -p "$db" --quiet --fix --fix-errors || failed=1
  else
    find "$@" -name '*.cpp' | sort | python3 "$root/scripts/clang_tidy_cached.py" \
      --clang-tidy "$clang_tidy" -p "$db" --cache "$tidy_cache" --jobs "$jobs" \
      --label "$package" || failed=1
  fi
}

tidy splat-core "$build/core" "$core/src" "$core/tests" "$core/tools"
tidy splatkit-engine "$build/engine" "$engine/src" "$engine/tests"
tidy splatkit-android "$build/android" "$android" "$android_tests"
# clang-tidy's fixes do not keep the formatting.
(( fix )) && format -i
(( fix )) || find "$tidy_cache" -type f -mtime +"$tidy_cache_days" -delete
if (( failed )); then
  echo "clang-tidy found problems; scripts/lint-cpp.sh --fix applies the ones it can"
  exit 1
fi
echo "clean"
