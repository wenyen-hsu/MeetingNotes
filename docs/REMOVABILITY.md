# 移除性實證（REMOVABILITY，D-07／C-30）

執行日期：2026-12-11（Asia/Taipei）

指令：`scripts/verify_removability.sh --with-app`

腳本在暫存複本中：(1) 刪除 `Packages/MeetingKit/Sources/ChunkingAndStitching/` 與 `Tests/ChunkingAndStitchingTests/`；(2) 從 `Package.swift` 刪除 3 行標記 `// REMOVABLE:ChunkingAndStitching` 的行（product 清單、target、test target）；(3) 不修改任何 Swift 原始碼（`App/AppComposition.swift` 以 `#if canImport(ChunkingAndStitching)` 隔離，模組不存在時注入 `PassthroughSegmentationStrategy`＋`SingleChunkAlignmentEngine`）；(4) `swift build`、`swift test`、`xcodebuild`（macOS App）。

結果：**通過**（退出碼 0）。

```
==> 複製專案到 <tmp>
==> 刪除 Sources/ChunkingAndStitching 與 Tests/ChunkingAndStitchingTests
==> 從 Package.swift 移除標記 REMOVABLE:ChunkingAndStitching 的行：
21:            "ChunkingAndStitching", // REMOVABLE:ChunkingAndStitching
34:        .target(name: "ChunkingAndStitching", dependencies: ["MeetingCore"]), // REMOVABLE:ChunkingAndStitching
50:        .testTarget(name: "ChunkingAndStitchingTests", dependencies: ["ChunkingAndStitching", "Orchestration", "GeminiClient", "TranscriptParsing", "ChineseConversion", "Persistence", "MeetingKitTestSupport"]), // REMOVABLE:ChunkingAndStitching
==> 確認沒有任何 Swift 原始碼需要修改（AppComposition 以 #if canImport 隔離）
<tmp>/App/AppComposition.swift:10:import ChunkingAndStitching
==> swift build
[272 / 283]
[280 / 283] AudioCapture
Build complete! (6.90 sec)
==> swift test（其餘套件）
	 Executed 11 tests, with 0 failures (0 unexpected) in 0.025 (0.026) seconds
	 Executed 11 tests, with 0 failures (0 unexpected) in 0.025 (0.027) seconds
	 Executed 17 tests, with 0 failures (0 unexpected) in 0.234 (0.236) seconds
	 Executed 17 tests, with 0 failures (0 unexpected) in 0.234 (0.237) seconds
	 Executed 19 tests, with 0 failures (0 unexpected) in 0.740 (0.741) seconds
	 Executed 19 tests, with 0 failures (0 unexpected) in 0.740 (0.742) seconds
	 Executed 22 tests, with 0 failures (0 unexpected) in 0.040 (0.041) seconds
	 Executed 22 tests, with 0 failures (0 unexpected) in 0.040 (0.043) seconds
	 Executed 25 tests, with 0 failures (0 unexpected) in 0.029 (0.031) seconds
	 Executed 25 tests, with 0 failures (0 unexpected) in 0.029 (0.032) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 0.457 (0.459) seconds
	 Executed 9 tests, with 0 failures (0 unexpected) in 0.026 (0.027) seconds
	 Executed 9 tests, with 0 failures (0 unexpected) in 0.026 (0.028) seconds
	 Executed 9 tests, with 0 failures (0 unexpected) in 0.126 (0.127) seconds
	 Executed 9 tests, with 0 failures (0 unexpected) in 0.126 (0.128) seconds
==> xcodebuild（macOS App，未含切片模組）
** BUILD SUCCEEDED **
==> OK：移除 ChunkingAndStitching 後仍可建置，其餘測試全綠
```
