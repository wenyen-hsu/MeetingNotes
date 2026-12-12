# AGENTS.md

- 專案規格：`~/Downloads/gemini-meeting-app-devin-spec.md`（會議紀錄摘要 App）。UI 文字一律繁體中文（台灣）。
- 產生 Xcode 專案：`xcodegen generate`（修改 `project.yml`，不要手改 `.xcodeproj`）。
- 邏輯層測試：`cd Packages/MeetingKit && swift test`（測試名 `test_<案例編號>_...`，一律 Mock，不可連真實 API）。
- App 建置：`xcodebuild -project MeetingNotes.xcodeproj -scheme MeetingNotes -destination 'platform=macOS' -derivedDataPath build/dd build`；iOS 用 `generic/platform=iOS Simulator`。
- UI 測試：iOS Simulator 可跑（`platform=iOS Simulator,name=iPhone 17`）；macOS 需使用者授權 UI 自動化。
- 可移除性：`scripts/verify_removability.sh --with-app`。
- 發佈：`scripts/build_macos_release.sh`（Developer ID 簽章＋`asc notarization` 公證＋staple，輸出 `dist/`）。
- 禁止把 API Key 寫進程式碼／測試／log；`x-goog-api-key` 只能出現在 `GeminiRequestBuilder`；`cmn-Hans-CN` 只能出現在 `ForbiddenLanguageCodes`。
- Apple Watch：`WatchApp/`（watchOS target `MeetingNotesWatch`，嵌入 iOS App）、`Shared/WatchLink.swift`、`App/Watch/PhoneWatchBridge.swift`。模擬器配對測試：`MEETINGNOTES_WATCH_AUTOTEST=1`（Debug）會自動送開始→結束。
- TestFlight：Release 組態＝Apple Distribution 簽章＋App Store profiles（`MeetingNotes AppStore`／`MeetingNotes Watch AppStore`）；Debug＝開發簽章。上傳：`asc builds upload --ipa <ipa> --app <APP_ID>（以 `asc apps list` 查詢）`。匯出用 `method: app-store-connect`。
