#!/bin/bash
# Installs Meetsmith on this Mac.
#   curl -fsSL https://raw.githubusercontent.com/Meetsmith-app/meetsmith/main/install.sh | bash
# Downloads the latest release, or builds from source when no release can be downloaded.
# Never asks for your password: it installs to /Applications when you can write there, otherwise to ~/Applications.
# Options: MEETSMITH_VERSION=0.2.0 for a specific release, MEETSMITH_FROM_SOURCE=1 to always build.
set -euo pipefail

main() {
  local repo="${MEETSMITH_REPO:-Meetsmith-app/meetsmith}"
  local asset="Meetsmith-macOS.zip"
  local bold=$'\033[1m' orange=$'\033[38;2;242;106;46m' reset=$'\033[0m'
  say() { printf '%s==>%s %s\n' "$orange" "$reset" "$1"; }
  fail() { printf '%sMeetsmith:%s %s\n' "$bold" "$reset" "$1" >&2; exit 1; }

  [ "$(uname -s)" = "Darwin" ] || fail "Meetsmith runs on macOS. Windows and Linux are planned."
  local major; major="$(sw_vers -productVersion | cut -d. -f1)"
  [ "$major" -ge 26 ] 2>/dev/null || fail "Meetsmith needs macOS 26 or later. This Mac runs $(sw_vers -productVersion)."

  local work; work="$(mktemp -d)"
  # Expanded now: the trap runs after main returns, when the local is gone.
  trap "rm -rf '$work'" EXIT

  local url
  if [ -n "${MEETSMITH_VERSION:-}" ]; then url="https://github.com/$repo/releases/download/v${MEETSMITH_VERSION#v}/$asset"
  else url="https://github.com/$repo/releases/latest/download/$asset"; fi

  local app=""
  # The ready-made app is for Apple silicon; Intel Macs build it from source.
  [ "$(uname -m)" = "arm64" ] || MEETSMITH_FROM_SOURCE=1
  if [ "${MEETSMITH_FROM_SOURCE:-0}" != "1" ]; then
    say "Downloading Meetsmith"
    if curl -fL --progress-bar -o "$work/$asset" "$url"; then
      ditto -x -k "$work/$asset" "$work/unpacked"
      test -d "$work/unpacked/Meetsmith.app" || fail "The download didn't contain Meetsmith.app."
      app="$work/unpacked/Meetsmith.app"
    else
      say "No release to download, so building from source instead"
    fi
  fi

  if [ -z "$app" ]; then
    command -v git >/dev/null && command -v swift >/dev/null || fail "Building needs Xcode 26 or its command line tools. Install them with: xcode-select --install"
    say "Getting the source"
    git clone --depth 1 "https://github.com/$repo.git" "$work/source"
    say "Building (this takes a few minutes)"
    (cd "$work/source" && scripts/build-app.sh release)
    test -d "$work/source/build/Meetsmith.app" || fail "The build didn't produce Meetsmith.app."
    app="$work/source/build/Meetsmith.app"
  fi

  local dest="/Applications"
  [ -w "$dest" ] || { dest="$HOME/Applications"; mkdir -p "$dest"; }

  if pgrep -xq Meetsmith; then fail "Meetsmith is running. Quit it from its menu bar icon, then run this again."; fi
  if test -d "$dest/Meetsmith.app"; then
    say "Replacing the Meetsmith in $dest (your notes stay where they are)"
    rm -rf "$dest/Meetsmith.app"
  fi
  ditto "$app" "$dest/Meetsmith.app"
  xattr -dr com.apple.quarantine "$dest/Meetsmith.app" 2>/dev/null || true

  say "${bold}Meetsmith is in $dest${reset}"
  echo "    Next: open it, pick your AI in the first screen, and record your first meeting."
  open "$dest/Meetsmith.app"
}

main "$@"
