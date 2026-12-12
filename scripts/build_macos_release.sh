#!/usr/bin/env bash
# macOS 發佈版：archive → export（Developer ID）→ 公證（asc notarization）→ staple → dist/
# 用法：scripts/build_macos_release.sh [--skip-notarize]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
BUILD="$ROOT/build/release"
DIST="$ROOT/dist"
rm -rf "$BUILD"; mkdir -p "$BUILD" "$DIST"

xcodegen generate >/dev/null
echo "==> archive"
xcodebuild archive -project MeetingNotes.xcodeproj -scheme MeetingNotes -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$BUILD/MeetingNotes.xcarchive" -derivedDataPath "$BUILD/dd" -quiet
echo "==> export (developer-id)"
xcodebuild -exportArchive -archivePath "$BUILD/MeetingNotes.xcarchive" -exportPath "$BUILD/export" \
  -exportOptionsPlist scripts/ExportOptions-DeveloperID.plist -quiet
APP="$BUILD/export/MeetingNotes.app"
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -dvv "$APP" 2>&1 | grep -E "Authority=Developer ID Application|Timestamp|TeamIdentifier"

if [[ "${1:-}" != "--skip-notarize" ]]; then
  echo "==> notarize"
  ditto -c -k --keepParent "$APP" "$BUILD/MeetingNotes.zip"
  asc notarization submit --file "$BUILD/MeetingNotes.zip" --wait --poll-interval 20s --timeout 45m
  xcrun stapler staple "$APP"
  spctl -a -vv -t exec "$APP"
fi

rm -rf "$DIST/MeetingNotes.app"
ditto "$APP" "$DIST/MeetingNotes.app"
ditto -c -k --keepParent "$DIST/MeetingNotes.app" "$DIST/MeetingNotes-macOS.zip"
echo "==> 完成：$DIST/MeetingNotes.app"
