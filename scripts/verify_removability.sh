#!/usr/bin/env bash
# D-07 / C-30：在暫存複本中刪除 ChunkingAndStitching 模組，證明其餘部分仍可建置、測試全綠。
# 用法：scripts/verify_removability.sh [--with-app]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d -t meetingnotes-removability)"
trap 'rm -rf "$WORK"' EXIT

echo "==> 複製專案到 $WORK"
rsync -a --exclude '.build' --exclude 'build' --exclude 'DerivedData' --exclude '.git' "$ROOT/" "$WORK/"
PKG="$WORK/Packages/MeetingKit"

echo "==> 刪除 Sources/ChunkingAndStitching 與 Tests/ChunkingAndStitchingTests"
rm -rf "$PKG/Sources/ChunkingAndStitching" "$PKG/Tests/ChunkingAndStitchingTests"

echo "==> 從 Package.swift 移除標記 REMOVABLE:ChunkingAndStitching 的行："
grep -n "REMOVABLE:ChunkingAndStitching" "$PKG/Package.swift" | grep -v "^[0-9]*:// " || true
grep -v '// REMOVABLE:ChunkingAndStitching$' "$PKG/Package.swift" > "$PKG/Package.swift.new"
mv "$PKG/Package.swift.new" "$PKG/Package.swift"
if grep -q '"ChunkingAndStitching' "$PKG/Package.swift"; then echo "Package.swift 仍引用 ChunkingAndStitching" >&2; exit 1; fi

echo "==> 確認沒有任何 Swift 原始碼需要修改（AppComposition 以 #if canImport 隔離）"
if grep -rn "import ChunkingAndStitching" "$PKG/Sources" "$PKG/Tests" "$WORK/App" | grep -v "#if canImport" ; then
  grep -rn -B1 "import ChunkingAndStitching" "$WORK/App" | grep -q "canImport(ChunkingAndStitching)" || { echo "有未隔離的 import" >&2; exit 1; }
fi

echo "==> swift build"
(cd "$PKG" && swift build 2>&1 | tail -3)
echo "==> swift test（其餘套件）"
(cd "$PKG" && swift test 2>&1 | grep -E "Executed .* tests|error:" | sort -u | tail -15)
(cd "$PKG" && swift test >/dev/null 2>&1) || { echo "swift test 失敗" >&2; exit 1; }

if [[ "${1:-}" == "--with-app" ]]; then
  echo "==> xcodebuild（macOS App，未含切片模組）"
  (cd "$WORK" && xcodegen generate >/dev/null && xcodebuild -project MeetingNotes.xcodeproj -scheme MeetingNotes -destination 'platform=macOS' -derivedDataPath "$WORK/DerivedData" CODE_SIGNING_ALLOWED=NO build 2>&1 | grep -E "BUILD (SUCCEEDED|FAILED)|error:" | head -20)
  (cd "$WORK" && xcodebuild -project MeetingNotes.xcodeproj -scheme MeetingNotes -destination 'platform=macOS' -derivedDataPath "$WORK/DerivedData" CODE_SIGNING_ALLOWED=NO build >/dev/null 2>&1) || { echo "App 建置失敗" >&2; exit 1; }
fi

echo "==> OK：移除 ChunkingAndStitching 後仍可建置，其餘測試全綠"
