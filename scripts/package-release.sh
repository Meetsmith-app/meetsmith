#!/bin/bash
# Builds a universal Meetsmith.app and zips it as dist/Meetsmith-macOS.zip, the file install.sh downloads.
# Usage: MEETSMITH_VERSION=0.1.0 scripts/package-release.sh (CI runs this when VERSION changes)
set -euo pipefail
cd "$(dirname "$0")/.."
MEETSMITH_SIGN_IDENTITY="${MEETSMITH_SIGN_IDENTITY:--}" MEETSMITH_UNIVERSAL=1 scripts/build-app.sh release
test -d build/Meetsmith.app
mkdir -p dist
rm -f dist/Meetsmith-macOS.zip
ditto -c -k --sequesterRsrc --keepParent build/Meetsmith.app dist/Meetsmith-macOS.zip
shasum -a 256 dist/Meetsmith-macOS.zip | tee dist/Meetsmith-macOS.zip.sha256
