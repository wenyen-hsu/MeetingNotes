<p align="center"><img src="docs/images/icon.png" width="128" alt="會議紀錄 App 圖示"></p>

<h1 align="center">會議紀錄（MeetingNotes）</h1>

<p align="center">
  <b>繁體中文</b> ｜ <a href="README.en.md">English</a>
</p>

<p align="center">
  錄下會議或匯入音檔，用你自己的 Gemini API Key，得到<b>有講者標示、台灣繁體、可搜尋、可點擊跳播</b>的逐字稿，以及結構化的會議紀錄。<br>
  SwiftUI 原生 App：iPhone／iPad／Apple Silicon Mac，並可用 Apple Watch 遙控 iPhone 錄音。
</p>

<p align="center">
  <img src="docs/images/transcript.png" width="49%" alt="逐字稿畫面">
  <img src="docs/images/summary.png" width="49%" alt="會議摘要畫面">
</p>

---

## 下載

**macOS（Apple Silicon，macOS 14+）**：[Releases 頁面](https://github.com/wenyen-hsu/MeetingNotes/releases/latest)下載已簽章公證的 `MeetingNotes-macOS.zip`，解壓後拖進「應用程式」即可。iPhone／iPad／Apple Watch 版請從原始碼建置（見下文）。

## 這是什麼

「會議紀錄」是一個**自備金鑰（BYOK）**的會議轉錄與摘要工具：

1. **錄音或匯入**：App 內錄音（AAC `.m4a`），或匯入 `.m4a`／`.wav`／`.aac`；`.caf`、`.mp3`、`.aiff`、`.flac` 會先在本機轉成 m4a。Mac 版可直接把音檔拖進視窗。
2. **轉錄**：呼叫 Google `gemini-transcribe-1`（`verbatim` 模式），取得逐字稿、**講者標籤**與**逐字時間戳**。
3. **台灣繁體**：真人台灣國語的轉錄結果實測幾乎都是簡體，所以一律經 **OpenCC `s2twp`** 轉成台灣繁體與台灣慣用詞（軟件→軟體、信息→資訊、服務器→伺服器）。模型原文仍會保留。
4. **會議摘要**：再呼叫 `gemini-3.5-flash-lite` 產生結構化紀錄：標題、摘要、討論重點、決議、待辦事項（負責人／期限）、開放問題。
5. **整理與匯出**：點段落即可跳播；講者可改名、合併；全文搜尋（繁體或原文都能搜）；可編輯；匯出或複製 Markdown。

整個流程**沒有任何中介伺服器**：App 直接連線 `generativelanguage.googleapis.com`，你的 API Key 只存在本機 Apple Keychain。

## 主要功能

| 功能 | 說明 |
|---|---|
| 🎙️ 錄音 | AAC m4a，三種音質（標準 44.1 kHz／高音質 48 kHz／省空間 16 kHz）、即時波形、暫停／繼續；iOS 支援背景錄音與中斷（來電）恢復 |
| 📥 匯入 | `.fileImporter`、Mac 拖放、Finder「打開檔案」；上傳時明確指定 MIME（`audio/m4a`、`audio/wav`、`audio/aac`），不依賴伺服器自動判斷 |
| 🗣️ 講者區分 | 支援最多 8 位講者；可改名、改顏色、合併與復原合併；需要確認的講者會以橫幅提示，並給出「建議合併到…」 |
| ✂️ 15 分鐘切片 | 官方的說話者區分只支援 ≤15 分鐘的錄音。長音檔會自動切成 900 秒、重疊 30 秒的片段，再以**重疊區的時間證據**對齊各段講者（各段編號會重排，不能直接沿用）。此模組可在設定關閉，也能整個刪除 |
| 🇹🇼 繁體轉換 | 內建 OpenCC 1.4.2 `s2twp`（純 Swift 實作＋官方字典），**以段落為單位**轉換，才能正確轉換詞彙；保留原文 |
| 📚 自訂詞彙 | 專有名詞、人名、產品名（上限 1,000 筆），提高辨識率；每場會議也可加額外詞彙 |
| 📝 摘要 | 模板：預設／精簡／僅待辦／自訂提示詞；「不得編造」「只輸出 JSON」兩條規則一律保留；長逐字稿自動分段摘要再合併 |
| 🔁 三種重跑 | **重新轉錄**（重新上傳）、**重新組裝**（用已存的原始回應重跑解析、合併與繁轉，不打 API）、**重新摘要**（只打文字模型） |
| 💾 本地保存 | 每場會議一個資料夾（音檔、原始回應、逐字稿、摘要，皆為 JSON），原子寫入；中斷後可從未完成的段落續跑 |
| 💵 費用估算 | 依回傳 token 數乘牌價推算（**估算，非實際帳單**） |

<p align="center"><img src="docs/images/settings.png" width="60%" alt="設定畫面"></p>

## Mac 原生體驗

Mac 版依照 Apple Human Interface Guidelines 設計，操作方式和內建 App 一致：

- **標題列**：直接點標題即可重新命名，副標題顯示日期、長度與估算費用；工具列可自訂（顯示方式 › 自訂工具列）。
- **側邊欄**：依「今天／昨天／過去 7 天／本月」分組，需要確認講者的會議會顯示徽章；按 Delete 鍵刪除、⌘Z 復原。
- **尋找列**：⌘F 在逐字稿中尋找（繁體或原文都能搜），⌘G／⇧⌘G 上下切換，Esc 關閉。
- **分頁式設定視窗**（⌘,）：Gemini、轉錄、詞彙、摘要、隱私。
- **系統整合**：Dock 選單（新錄音、匯入音檔）、處理中的 Dock 徽章、在背景完成時的通知、Spotlight 搜尋會議標題與摘要、分享選單、Finder 拖放與「打開檔案」。
- 支援深色模式、系統強調色、VoiceOver、Reduce Motion。

| 動作 | 快速鍵 |
|---|---|
| 新錄音／匯入音檔 | ⌘N／⌘O |
| 匯出／拷貝 Markdown | ⌘E／⇧⌘C |
| 逐字稿／會議摘要 | ⌘1／⌘2 |
| 尋找／下一個／上一個 | ⌘F／⌘G／⇧⌘G |
| 開始轉錄／取消處理 | ⌘R／⌘. |
| 重新轉錄／重新組裝／重新產生摘要 | ⇧⌘R／⌥⌘R／⌥⌘S |
| 顯示原文 | ⌃⌘R |
| 播放／暫停 | ⌥⌘P |
| 倒退／快轉 15 秒 | ⌥⌘←／⌥⌘→ |
| 加快／減慢速度 | ⌥⌘]／⌥⌘[ |
| 移到垃圾桶／復原 | ⌘⌫（或 Delete）／⌘Z |
| 設定 | ⌘, |

## Apple Watch 遙控 iPhone 錄音

iPhone 版附帶一個 Apple Watch App：在手錶上按**開始／暫停／繼續／結束**，由 **iPhone 麥克風**錄音（收音比手錶好）。

- **啟動方式**：手錶上的「會議紀錄」App、Siri（「用會議紀錄開始錄音」／「用會議紀錄結束錄音」）、捷徑 App，或 Apple Watch Ultra 的動作按鈕（指定為上述捷徑）。
- **結束後**：錄音存成一場會議。若已設定 Key、已同意隱私說明、且未開啟「每次上傳前確認」，會**自動開始轉錄＋摘要**（設定 › 隱私 › 「Apple Watch 結束錄音後自動開始轉錄」可關閉）。手錶會顯示最近一場會議的處理狀態。
- **連線方式**：WatchConnectivity，只傳控制指令與狀態，不傳音訊、逐字稿或 API Key。
- **限制**：iOS 不允許 App 在背景**開始**錄音。從手錶開始前，請先在 iPhone 上打開「會議紀錄」；錄音開始後可以鎖定 iPhone 或切到其他 App，錄音會持續，也能從手錶結束。（模擬器不會強制這個限制，真機行為待驗收。）
- **安裝到實機**：手錶 App 需要以你的 Apple Developer 帳號、**Apple Development** 憑證簽章，並註冊 iPhone／Apple Watch。Developer ID 憑證只能用來簽 Mac App。

## 安全與隱私

- **API Key 只存在 Apple Keychain**（`kSecClassGenericPassword`，不同步 iCloud、不設 access group）。不寫入 UserDefaults、設定檔、log 或匯出檔，也不出現在網址列。只放在 HTTPS header `x-goog-api-key`。
- 型別 `SecretString` 在任何描述或編碼時都輸出 `<redacted>`；顯示給使用者的錯誤訊息會先遮蔽任何 `AIza…` 樣式的字串。
- **只會傳送給 Google 的資料**：音訊（或其切片），以及產生摘要時的逐字稿文字。請求一律 `store:false`，轉錄完成（或取消）後會刪除 Files API 上的暫存檔。
- 設定頁常駐警告：**機密會議請使用付費層（Paid Tier）API Key**。免費層上傳的內容可能被 Google 用於改進產品並由人工審閱；本 App **無法判斷**你的 Key 屬於免費層或付費層。
- 不含任何分析、廣告或崩潰回報 SDK。Mac 版啟用 App Sandbox 與 Hardened Runtime。
- **本 repo 不含任何真實 API Key**：所有自動化測試都使用 Mock 與實測 JSON fixture，不讀取 `GEMINI_API_KEY`，也不連網。

## 安裝與使用

### macOS（Apple Silicon，macOS 14+）

從原始碼建置（見下方），或使用 `scripts/build_macos_release.sh` 產生已簽章＋公證的 `dist/MeetingNotes.app`，拖進「應用程式」資料夾即可。

### 第一次使用

1. 到 [Google AI Studio](https://aistudio.google.com/apikey) 建立 Gemini API Key（機密會議請用已啟用計費的專案）。
2. 打開 App →「設定」（Mac：<kbd>⌘</kbd><kbd>,</kbd>；iPhone／iPad：齒輪）→ 貼上 Key →「儲存」→「測試連線」。
3. 回到主畫面：「新錄音」或「匯入音檔」→「開始轉錄」。第一次會出現隱私說明，勾選「我已了解」後繼續。
4. 完成後切換「逐字稿」與「會議摘要」分頁；點段落跳播，點講者名稱可改名或合併；右上角「更多」可匯出 Markdown。

## 從原始碼建置

需求：Xcode 15.4+（已在 Xcode 27.2 驗證）、[XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）。

```bash
git clone https://github.com/wenyen-hsu/MeetingNotes.git
cd MeetingNotes
xcodegen generate                 # 由 project.yml 產生 MeetingNotes.xcodeproj
open MeetingNotes.xcodeproj
```

命令列：

```bash
xcodebuild -scheme MeetingNotes -destination 'platform=macOS' build
xcodebuild -scheme MeetingNotes -destination 'generic/platform=iOS Simulator' build
```

`project.yml` 預設以 `Developer ID Application`（Team `QSJ2X775UA`）簽章 macOS 版。Fork 後請把 `DEVELOPMENT_TEAM` 換成自己的 Team ID。

macOS 發佈版（archive → Developer ID export → 公證 → staple）：

```bash
scripts/build_macos_release.sh            # 需要已設定 asc（App Store Connect API key）
scripts/build_macos_release.sh --skip-notarize
```

## 測試

```bash
cd Packages/MeetingKit && swift test                                                  # 邏輯層：150 個測試
xcodebuild test -scheme MeetingNotes -destination 'platform=iOS Simulator,name=iPhone 17'   # UI 測試 U-01〜U-05
scripts/verify_removability.sh --with-app                                             # 證明切片模組可整個刪除
```

測試方法以規格的案例編號命名（`test_P03_wholeSecondDuration`），涵蓋：JSON 容錯解析（P）、OpenCC 繁轉（O）、切片與跨段講者對齊（C）、API 請求組裝與錯誤重試（G）、Keychain 與設定（K）、段落組成（T）、保存與匯出（L）、摘要（S）、整合流程（I）、UI（U）。對照表見 [`docs/TRACEABILITY.md`](docs/TRACEABILITY.md)。

## 架構

```
App/                          SwiftUI（AppComposition.swift 為唯一組裝點；Watch/ 為 iPhone 端手錶橋接）
WatchApp/                     watchOS App（遙控 iPhone 錄音、Siri／捷徑 App Intents）
Shared/                       iPhone 與手錶共用的訊息格式
Packages/MeetingKit/Sources/
  MeetingCore/                資料模型、全部 protocol、設定驗證、TranscriptAssembler、直通實作
  AudioCapture/               錄音、匯入、上傳 MIME 決策、轉檔
  GeminiClient/               請求組裝、Files API、錯誤分類與重試、測試連線
  TranscriptParsing/          容錯 JSON 解析（UTF-8 位元組位移、"12s"、缺 speaker 欄位…）
  ChineseConversion/          OpenCC s2twp、降級轉換、直通
  Summarization/              generateContent 結構化摘要、降級、長逐字稿分段
  SecretsAndSettings/         Keychain、settings.json
  Persistence/                本地 JSON 保存、Markdown 匯出
  Orchestration/              TranscriptionOrchestrator／MeetingPipeline（只依賴 protocol）
  ChunkingAndStitching/       ★可整個刪除：15 分鐘切片＋跨段講者對齊
```

```mermaid
flowchart LR
  A[錄音／匯入] --> B[切片<br/>可關閉]
  B --> C[Files API 上傳]
  C --> D[gemini-transcribe-1<br/>Interactions API]
  D --> E[容錯解析]
  E --> F[跨段講者對齊]
  F --> G[段落組成＋OpenCC s2twp]
  G --> H[gemini-3.5-flash-lite 摘要]
  H --> I[本地保存／Markdown]
```

相依方向由 SwiftPM 強制：所有模組只依賴 `MeetingCore`；主流程不 import 切片模組。App 以 `#if canImport(ChunkingAndStitching)` 注入，日後官方取消 15 分鐘上限時，刪除該模組不需修改任何 Swift 程式碼。

## 已知限制

- 超過 15 分鐘的真實錄音、多於 3 位講者、搶話情境的切片對齊，目前只有合成資料測試，尚待真機驗收（[`docs/DEVICE_ACCEPTANCE.md`](docs/DEVICE_ACCEPTANCE.md)）。
- 網路中斷但伺服器已處理時，重試可能造成小額重複計費。
- App 被強制關閉時，進行中的 m4a 錄音可能無法復原。
- macOS 的 XCUITest 需在 Xcode 中授權 UI 自動化後才能執行。

## 文件

- [`docs/DECISIONS.md`](docs/DECISIONS.md)：設計決策
- [`docs/ENVIRONMENT.md`](docs/ENVIRONMENT.md)：開發環境與測試執行紀錄
- [`docs/TRACEABILITY.md`](docs/TRACEABILITY.md)：實測證據 → 設計 → 測試
- [`docs/REMOVABILITY.md`](docs/REMOVABILITY.md)：切片模組可移除性實證
- [`docs/DEVICE_ACCEPTANCE.md`](docs/DEVICE_ACCEPTANCE.md)：真機驗收清單

## 第三方

- [OpenCC](https://github.com/BYVoid/OpenCC) 1.4.2 字典（Apache License 2.0），位於 `Packages/MeetingKit/Sources/ChineseConversion/Dictionary/`。
