# 設計決策紀錄（DECISIONS）

開發書未明寫、或實作時需要取捨的決定。日期皆為 2026-12-11（Asia/Taipei）。

| # | 決定 | 理由 |
|---|---|---|
| DC-D01 | **OpenCC：不用 SwiftyOpenCC，改為打包 OpenCC 1.4.2 官方文字字典＋自行實作最長匹配**（開發書 3.6-5 的第二備案）。依 `s2twp.json`（ver.1.4.2）實作：CJK 相容字正規化 → `STPhrases ∪ STPhrases_GeneratedFromRegionalPhrases` 最大匹配分詞（連續未匹配字合為一段）→ `[phrases｜STCharacters]` → `[TWPhrases｜TWVariantsPhrases｜TWVariants]`（short_circuit）。`STPhrases_GeneratedFromRegionalPhrases.txt` 依官方 `generate_st_phrases_from_regional_phrases.py` 的規則以 OpenCC 1.4.2（Python）`t2s` 產生。 | SwiftyOpenCC 最後版本 v2.0.0-beta（2021）內含的字典較舊（OpenCC 1.1.x），會讓 O-09 的預期值（1.4.2）出現差異；且其 C++ 目標需在 iOS／macOS 編譯。純 Swift 方案零相依、兩平台皆可 link。驗證：把開發書中 1,137 行中文先 `t2s` 再分別用 Python OpenCC 1.4.2 與本實作轉 `s2twp`，**1,137／1,137 完全一致**；O-01〜O-19 預期值全部與 1.4.2 相同，無需調整。字典授權 Apache-2.0（`Dictionary/LICENSE`）。 |
| DC-D02 | 共用協定（`HTTPTransport`、`SecretString`、`TranscriptionService`、`MeetingStore`、`AppSettings`、`ForbiddenLanguageCodes`、`PaidTierWarning` 等）放在 `MeetingCore`。 | 依相依方向，`Summarization`、`Orchestration`、`SecretsAndSettings` 只能依賴 `MeetingCore`。 |
| DC-D03 | 摘要模組透過 `GeminiAuthorizedTransport`（`MeetingCore` 的 protocol）送請求；實作 `GeminiAuthenticatedTransport` 在 `GeminiClient`，由它加上 Key header。 | 讓 `x-goog-api-key` 字面值只出現在 `GeminiRequestBuilder`（D-05），且 `Summarization` 不必依賴 `GeminiClient`。 |
| DC-D04 | 協定名稱 `TranscriptResponseParsing`（而非 `TranscriptParsing`）。 | 避免與 SwiftPM 模組 `TranscriptParsing` 同名造成型別解析衝突。 |
| DC-D05 | App 只連結單一 product `MeetingKit`（包含所有 target）。移除切片模組只需刪 `Package.swift` 中 3 行標記 `REMOVABLE:ChunkingAndStitching` 的行，不需改 Xcode 專案或 Swift 原始碼。 | D-07 可移除性實證更單純。 |
| DC-D06 | 跨段 `coverage = 被採用配對的共現秒數 / 全部共現秒數`。 | 開發書寫「/ 重疊區有聲總秒數」，但搶話時共現可重複計算使比值 > 1；以共現總量為分母在 S1（無搶話）時與原定義相同，S7 則正確地 < 0.8。 |
| DC-D07 | `MeetingSummary` 增加欄位 `isUnstructured: Bool`（解碼缺省為 false）。 | 8.2「仍失敗 → 保留原始文字為摘要（未結構化）」需要可偵測的旗標。 |
| DC-D08 | 對齊時若某本地標籤在重疊區有證據（≥ 1 s）但最佳一對一指派沒有給它 ≥ 1 s 的配對 → 配發新 ID、`needsReview`、reason `.ambiguousMatch`。 | 開發書未定義此情形；依「不猜」原則。 |
| DC-D09 | 接縫時間取「選中停頓的中點」。 | 開發書只說「找停頓」；中點讓兩側 token 都不被截斷（C-28 依此定義）。 |
| DC-D10 | `.wav` 只在 16-bit 整數 PCM 時直接上傳，其餘（24-bit、float）轉 m4a；`.mp4` 視同 m4a。 | 6.7 決策表。 |
| DC-D11 | 測試連線先 `GET /v1beta/models?pageSize=1`，再盡力 `GET /v1beta/models/<id>`（404 → `.okModelNotListed` 只當提示）。 | 3.6-3。2026-12-11 以使用者 Key 實測：兩端點皆 200，`gemini-transcribe-1`、`gemini-3.5-flash-lite` 皆存在。 |
| DC-D12 | 8.5：待辦負責人若等於講者舊名稱，存字串、不綁 speakerID；改名後需「重新生成」。 | 開發書指定記入本檔。 |
| DC-D13 | 「重新組裝」保留使用者先前的講者改名、合併、顏色與「保持獨立」決定。 | 避免使用者手動整理被覆蓋；raw 不變。 |
| DC-D14 | macOS Keychain 在缺 Data Protection entitlement 時改用檔案型登入鑰匙圈（見 ENVIRONMENT R-10）。 | Developer ID 簽章且無 provisioning profile 的 App 無法使用 Data Protection Keychain；仍符合「只存 Apple Keychain、不同步、不寫 UserDefaults」。 |
| DC-D15 | 為方便開發者，App 啟動時若 Keychain 沒有 Key 且環境變數 `MEETINGNOTES_SEED_GEMINI_API_KEY` 有值，會一次性存入 Keychain；之後一律由使用者在設定頁管理。 | 使用者要求先放入本機既有的 Key，但正式流程仍是使用者自行填入。Key 從未寫入原始碼、設定檔或 log。 |
| DC-D16 | Debug 版提供「Mock 模式」與「建立示範會議」（`DemoMockServer`，只在 `#if DEBUG` 編譯）；`MEETINGNOTES_UITEST=1` 時使用暫存資料夾、獨立 Keychain service 與 Mock。Release 不含任何 Mock 程式碼。 | D-12、U-01〜U-05。 |
| DC-D17 | macOS App 支援以「打開檔案」／拖放匯入音檔（`CFBundleDocumentTypes` Viewer、`onOpenURL`）。 | 7.3 的拖放需求延伸；沙盒下由系統授權使用者選擇的檔案。 |
| DC-D18 | Bundle ID `com.wenyenhsu.MeetingNotes`、顯示名稱「會議紀錄」；macOS 以 Developer ID Application（QSJ2X775UA）簽章、啟用 Hardened Runtime 與 App Sandbox。 | 使用者要求在本機產生 Mac 簽章（開發書 N3 原本不要求簽章發佈）。 |
| DC-D19 | **macOS 原生化**（依 `ehmo/platform-design-skills` 的 macOS HIG skill）：完整選單列（檔案／編輯／顯示方式／會議／播放／輔助說明，所有動作皆有快速鍵）、標題列可直接改名＋副標題、統一式可自訂工具列（逐字稿／摘要分段控制、開始／重新轉錄、分享、更多）、側邊欄 source list 依日期分組＋需確認講者徽章、⌘F 尋找列（⌘G／⇧⌘G／Esc）、分頁式設定視窗、Dock 選單與進行中徽章、背景完成通知、Spotlight 索引（只含標題與摘要，不含逐字稿全文）、Reduce Motion。iOS 介面維持原樣。 | 使用者要求「做得很像 Mac 原生 App」。 |
| DC-D20 | 刪除會議改為「移到 App 內垃圾桶」，macOS 可用 Delete 鍵或 ⌘⌫ 刪除、⌘Z 復原，不另跳確認視窗；垃圾桶在下次啟動時清空。iOS 仍保留確認對話框。 | HIG Rule 5.5：以可復原取代確認。新增測試 `test_L04_trashAndRestoreForUndo`。 |
| DC-D21 | 付費層警告在 macOS 分頁式設定中放在「Gemini」（預設分頁，含 API Key）與「隱私」兩個分頁最上方；iOS 仍在設定頁最上方。 | 5.3 要求常駐、不可關閉；分頁式設定沒有單一「最上方」。 |
| DC-D22 | **Apple Watch 遙控 iPhone 錄音**（使用者選擇的方案 B）：watchOS App（watchOS 10+）透過 WatchConnectivity `sendMessage` 送出 start／pause／resume／stop／status，iPhone 端 `PhoneWatchBridge` 操作共用的 `RecordingController`，並以 `updateApplicationContext` 推送狀態與最近一場會議的處理狀態。只傳控制指令與狀態，不含音訊、逐字稿或 Key。另提供 App Intents（開始／結束會議錄音）給 Siri、捷徑與 Ultra 動作按鈕。 | iOS 不允許在背景開始錄音，所以手錶開始前需先打開 iPhone App；錄音開始後進入背景可持續（UIBackgroundModes audio）。模擬器（iPhone 17 iOS 26.5＋Watch Series 11 watchOS 26.4 配對）已驗證開始→結束流程；真機待驗收。 |
| DC-D23 | 錄音狀態抽成 `RecordingController`（App 內單一實例），iPhone／Mac 錄音畫面與手錶遙控共用；錄音畫面可「隱藏」而不中斷錄音，「捨棄錄音」才會刪除。 | 讓手錶開始的錄音能在 iPhone 畫面上看到並接手。 |
| DC-D24 | 新設定 `autoTranscribeAfterWatchStop`（預設開）：手錶結束錄音後，若已設定 Key、已同意隱私說明、且未開啟「每次上傳前確認」，自動開始轉錄。 | 讓「從手錶開始 → 結束」可一路完成，不用再拿出 iPhone；仍尊重上傳前確認與首次同意。 |
| DC-D25 | **TestFlight 發佈管道**：分發憑證（Apple Distribution）＋兩個 IOS_APP_STORE profiles 由 `asc` 建立；`project.yml` 的 Release 組態用分發簽章、Debug 用開發簽章。上傳用 `asc builds upload`。App 記錄與內部測試群組已建在 App Store Connect（ID 以 `asc apps list` 查詢，不寫入 repo）。 | 實機測試不需要開發者模式與裝置註冊，同時驗證正式發佈路徑。 |
