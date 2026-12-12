# 開發環境（ENVIRONMENT，Step 0）

檢查日期：2026-12-11（Asia/Taipei）。環境為使用者本機 Mac（非 Devin VM）。

| 項目 | 結果 |
|---|---|
| `sw_vers` | macOS 27.2.1（26B131），Apple Silicon（arm64） |
| `xcodebuild -version` | Xcode 27.2（27B52） |
| `swift --version` | Apple Swift 6.4.2（swiftlang-6.4.2.1.9）；套件 `swift-tools-version: 5.9`、語言模式 Swift 5 |
| `xcrun simctl list devices available` | iOS 27.0：iPhone 18 Pro／18 Pro Max／17e／Air／17、多款 iPad；iOS 27.1：iPhone Duo |
| 可用磁碟 | 約 282 GiB |
| 簽章身分 | `Developer ID Application: WenYen Hsu (QSJ2X775UA)` |
| 專案產生器 | XcodeGen 2.44.1（`project.yml` → `MeetingNotes.xcodeproj`） |

## 測試執行狀況

| 指令 | 結果 |
|---|---|
| `cd Packages/MeetingKit && swift test` | 全綠（P／O／C／G／K／T／L／S／I 共 150 個案例方法） |
| `xcodebuild -scheme MeetingNotes -destination 'generic/platform=iOS Simulator' build` | BUILD SUCCEEDED（D-01） |
| `xcodebuild -scheme MeetingNotes -destination 'platform=macOS' build` | BUILD SUCCEEDED（D-02，原生 macOS，非 Catalyst） |
| `xcodebuild test -scheme MeetingNotes -destination 'platform=iOS Simulator,name=iPhone 17'` | U-01〜U-05 全綠（含 U-04＝D-12 的 Mock 煙霧流程） |
| `xcodebuild test -scheme MeetingNotes -destination 'platform=macOS'` | **未能執行（記為跳過）**：XCUITest 在 macOS 需要使用者授權「UI 自動化模式」（`Timed out while enabling automation mode`），命令列無法代為輸入密碼。macOS 的 D-12 煙霧流程改以手動操作 Debug 版＋截圖驗證（示範會議 → Mock 回應 → 逐字稿與摘要皆顯示）。使用者在 Xcode 中執行一次並允許授權後即可跑。 |
| `scripts/verify_removability.sh --with-app` | 通過（見 `REMOVABILITY.md`） |

## R-10：Keychain

- macOS 命令列 `swift test`（未簽章的 xctest）沒有 `application-identifier` entitlement，Data Protection Keychain 會回 `errSecMissingEntitlement (-34018)`。`KeychainSecretStore` 會實際寫入一筆探測項目判斷可用性，不可用時改用 macOS 檔案型登入鑰匙圈（仍是 Apple Keychain，不會退回 UserDefaults／檔案）。
- 因此 K-04 在 macOS 命令列只斷言 class／service／account／不同步；`kSecAttrAccessibleAfterFirstUnlock` 的斷言只在 Data Protection backend（iOS／有 entitlement 的環境）執行。
- 以 Developer ID 簽章、未附 provisioning profile 的 macOS App 同樣走檔案型鑰匙圈（項目 ACL 綁定此 App 的簽章）。

## macOS 發佈版（2026-12-11）

- `scripts/build_macos_release.sh`：archive → export（`developer-id`，manual signing）→ `asc notarization submit --wait` → `stapler staple`。
- 公證結果：**Accepted**；`spctl -a -vv -t exec` → `accepted / source=Notarized Developer ID`。
- 簽章：`Developer ID Application: WenYen Hsu (QSJ2X775UA)`、Hardened Runtime、secure timestamp；entitlements 僅 `app-sandbox`、`network.client`、`device.audio-input`、`files.user-selected.read-write`（Release 無 `get-task-allow`）。
- 輸出：`dist/MeetingNotes.app`、`dist/MeetingNotes-macOS.zip`；已安裝到 `/Applications/MeetingNotes.app`。
- 真實 API 冒煙測試（使用者授權、非自動化測試）：22 秒合成語音 m4a → `gemini-transcribe-1` 回 2 位講者、逐字時間戳 → OpenCC 繁轉 → `gemini-3.5-flash-lite` 結構化摘要成功；usage 616 tokens（推算約 US$0.0011）。資料夾掃描無任何 Key 字串。
