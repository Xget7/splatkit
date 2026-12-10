#!/usr/bin/env bash
# Sourced by the lint scripts: `lint_tool <name>` prints the path of a pinned lint tool,
# downloading it into build/lint-tools on first use and refusing a file whose SHA-256 differs.
# Bumping a version means updating its URL and checksum together.

lint_tools_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/build/lint-tools"

# name -> "url sha256 [path inside the zip]"
lint_tool_source() {
  local swiftlint="https://github.com/realm/SwiftLint/releases/download/0.65.1"
  case "$1" in
    ktlint)
      echo "https://github.com/pinterest/ktlint/releases/download/1.8.0/ktlint" \
        "a3fd620207d5c40da6ca789b95e7f823c54e854b7fade7f613e91096a3706d75" ;;
    detekt)
      echo "https://github.com/detekt/detekt/releases/download/v1.23.8/detekt-cli-1.23.8-all.jar" \
        "2ce2ff952e150baf28a29cda70a363b0340b3e81a55f43e51ec5edffc3d066c1" ;;
    # Linux takes the static build, which needs no Swift toolchain; without SourceKit it
    # skips statement_position, which macOS still checks.
    swiftlint)
      case "$(uname -s)-$(uname -m)" in
        Darwin-*)
          echo "$swiftlint/portable_swiftlint.zip" \
            "c1e429b0599cf1b516f369a2d9ec04eaf0e436f3c12b637df8851fa52ff694d0" swiftlint ;;
        Linux-x86_64)
          echo "$swiftlint/swiftlint_linux_amd64.zip" \
            "caeed6f4a679c35539ffaf124f6c4ab4a8416917f7d8796279dc52b74026059d" swiftlint-static ;;
        Linux-aarch64)
          echo "$swiftlint/swiftlint_linux_arm64.zip" \
            "9ffa52f478e6d8eb485d37d14715ffac90abc81c58f3370d598bf75be05605f8" swiftlint-static ;;
        *) echo "SwiftLint ships no build for $(uname -s) $(uname -m)" >&2; return 1 ;;
      esac ;;
    *) echo "unknown lint tool: $1" >&2; return 1 ;;
  esac
}

lint_tool() {
  local name="$1" source url sha inner file
  source="$(lint_tool_source "$name")" || return 2
  read -r url sha inner <<<"$source"
  file="$lint_tools_dir/$sha/$(basename "$url")"
  if [[ ! -f "$file" ]]; then
    echo "fetching $url" >&2
    mkdir -p "$(dirname "$file")"
    if ! curl -fsSL -o "$file.part" "$url"; then
      rm -f "$file.part"
      echo "could not download $name; check the network" >&2
      return 2
    fi
    if [[ "$(shasum -a 256 "$file.part" | cut -d' ' -f1)" != "$sha" ]]; then
      rm -f "$file.part"
      echo "$name download does not match its pinned SHA-256" >&2
      return 2
    fi
    mv "$file.part" "$file"
  fi
  if [[ -n "${inner:-}" ]]; then
    local unpacked="$lint_tools_dir/$sha/unpacked"
    [[ -x "$unpacked/$inner" ]] || unzip -q -o "$file" -d "$unpacked" >&2
    file="$unpacked/$inner"
  fi
  echo "$file"
}
