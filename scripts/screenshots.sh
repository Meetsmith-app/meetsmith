#!/bin/bash
# Draws every Meetsmith screen from invented demo data into PNG files, in English and Hebrew.
# Nothing of yours is shown: the screens use a temporary, made-up library that is deleted afterwards.
# Usage: scripts/screenshots.sh            -> docs/screenshots/en and docs/screenshots/he
#        scripts/screenshots.sh --push     -> also commits them to the "media" branch and pushes it
set -euo pipefail
cd "$(dirname "$0")/.."
test -d build/Meetsmith.app || scripts/build-app.sh release
binary="build/Meetsmith.app/Contents/MacOS/Meetsmith"
for language in en he; do
  out="docs/screenshots/$language"
  rm -rf "$out"
  mkdir -p "$out"
  MEETSMITH_LANGUAGE="$language" "$binary" --snapshots "$(pwd)/$out"
done
echo "Screens saved in docs/screenshots"
if [ "${1:-}" = "--push" ]; then
  branch="$(git rev-parse --abbrev-ref HEAD)"
  git checkout -B media
  git add docs/screenshots
  git commit -m "Screenshots from the demo data"
  git push -f -u origin media
  git checkout "$branch"
  echo "Pushed to the media branch."
fi
