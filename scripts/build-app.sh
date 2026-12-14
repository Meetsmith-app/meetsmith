#!/bin/bash
# Builds build/Meetsmith.app.
# Signs with your Apple Development certificate when you have one, so macOS keeps the permissions between builds; otherwise ad hoc.
# Usage: scripts/build-app.sh [debug|release]
#   MEETSMITH_VERSION=1.2.0     version shown in About (defaults to the latest git tag, or 0.1.0)
#   MEETSMITH_UNIVERSAL=1       build for Apple silicon and Intel
#   MEETSMITH_SIGN_IDENTITY=... pick a signing identity by name or hash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-release}"
version="${MEETSMITH_VERSION:-$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)}"
version="${version:-0.1.0}"
arch_flags=()
if [ "${MEETSMITH_UNIVERSAL:-0}" = "1" ]; then arch_flags=(--arch arm64 --arch x86_64); fi

# Source paths are written relative to the project, so the app carries no folder or user name of the Mac that built it.
path_flags=(-Xswiftc -file-prefix-map -Xswiftc "$(pwd)=.")
swift build -c "$mode" "${arch_flags[@]+"${arch_flags[@]}"}" "${path_flags[@]}"
bin="$(swift build -c "$mode" "${arch_flags[@]+"${arch_flags[@]}"}" "${path_flags[@]}" --show-bin-path)/Meetsmith"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
# Assembled and signed outside the project: folders that iCloud or Finder watch add attributes that codesign refuses.
app="$work/Meetsmith.app"

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/en.lproj" "$app/Contents/Resources/he.lproj"
cp "$bin" "$app/Contents/MacOS/Meetsmith"
# Release builds drop debug symbols, which also hold build paths.
if [ "$mode" = "release" ]; then strip -S -x "$app/Contents/MacOS/Meetsmith"; fi
cp assets/icon/AppIcon.icns "$app/Contents/Resources/Meetsmith.icns"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>app.meetsmith.mac</string>
  <key>CFBundleName</key><string>Meetsmith</string>
  <key>CFBundleDisplayName</key><string>Meetsmith</string>
  <key>CFBundleExecutable</key><string>Meetsmith</string>
  <key>CFBundleIconFile</key><string>Meetsmith</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${version}</string>
  <key>CFBundleVersion</key><string>${version}</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>he</string></array>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
  <key>NSMicrophoneUsageDescription</key><string>Meetsmith transcribes what you say in a meeting. Transcription happens on your Mac, and the audio is deleted right after.</string>
  <key>NSAudioCaptureUsageDescription</key><string>Meetsmith transcribes what the other attendees say. Transcription happens on your Mac, and the audio is deleted right after.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Meetsmith turns the meeting into text on your Mac.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Meetsmith reads your meetings to offer recording on time and to know who attends. It never changes your calendar.</string>
  <key>NSAppleEventsUsageDescription</key><string>Meetsmith pauses Music or Spotify when recording starts, if you ask it to.</string>
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist" >/dev/null

cat > "$app/Contents/Resources/he.lproj/InfoPlist.strings" <<'STRINGS'
"CFBundleDisplayName" = "Meetsmith";
"NSMicrophoneUsageDescription" = "Meetsmith מתמלל את מה שאתה אומר בפגישה. התמלול נעשה במחשב שלך, והקול נמחק מיד אחריו.";
"NSAudioCaptureUsageDescription" = "Meetsmith מתמלל את מה ששאר המשתתפים אומרים. התמלול נעשה במחשב שלך, והקול נמחק מיד אחריו.";
"NSSpeechRecognitionUsageDescription" = "Meetsmith הופך את הפגישה לטקסט במחשב שלך.";
"NSCalendarsFullAccessUsageDescription" = "Meetsmith קורא את הפגישות שלך כדי להציע תיעוד בזמן ולדעת מי משתתף. הוא לא משנה דבר ביומן.";
"NSAppleEventsUsageDescription" = "Meetsmith משהה את Music או Spotify כשהתיעוד מתחיל, אם ביקשת.";
STRINGS
plutil -lint "$app/Contents/Resources/he.lproj/InfoPlist.strings" >/dev/null

# A stable identity keeps the Microphone and System Audio permissions across rebuilds.
# Published builds pass MEETSMITH_SIGN_IDENTITY=- so no personal certificate goes into the app.
identity="${MEETSMITH_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/ {print $2; exit}')}"
codesign --force --sign "${identity:--}" "$app"
codesign --verify --strict "$app"
mkdir -p build
rm -rf build/Meetsmith.app
ditto --noextattr --norsrc "$app" build/Meetsmith.app
codesign --verify build/Meetsmith.app
echo "$(pwd)/build/Meetsmith.app  (version ${version}, signed: ${identity:-ad hoc})"
if [ -z "$identity" ]; then
  echo "note: ad hoc signature. macOS may ask for the Microphone and System Audio permissions again after a rebuild." >&2
fi
