<p align="center"><img src="docs/images/icon.png" width="128" alt="MeetingNotes app icon"></p>

<h1 align="center">MeetingNotes（會議紀錄）</h1>

<p align="center">
  <a href="README.md">繁體中文</a> ｜ <b>English</b>
</p>

<p align="center">
  Record a meeting or import an audio file, bring your own Gemini API key, and get a <b>speaker-labelled, Taiwanese Traditional Chinese, searchable, click-to-seek</b> transcript plus structured meeting minutes.<br>
  Native SwiftUI app for iPhone, iPad and Apple Silicon Macs, with an Apple Watch app that controls iPhone recording.
</p>

<p align="center">
  <img src="docs/images/transcript.png" width="49%" alt="Transcript view">
  <img src="docs/images/summary.png" width="49%" alt="Meeting summary view">
</p>

---

## Download

**macOS (Apple Silicon, macOS 14+)**: grab the signed & notarized `MeetingNotes-macOS.zip` from the [Releases page](https://github.com/wenyen-hsu/MeetingNotes/releases/latest), unzip, and drag into Applications. For iPhone/iPad/Apple Watch, build from source (see below).

## What it does

MeetingNotes is a **bring-your-own-key (BYOK)** meeting transcription and summarization tool:

1. **Record or import.** Record in-app (AAC `.m4a`), or import `.m4a`, `.wav` or `.aac`. `.caf`, `.mp3`, `.aiff` and `.flac` are converted to m4a on device first. On the Mac you can drop a file onto the window.
2. **Transcribe.** The app calls Google `gemini-transcribe-1` in `verbatim` mode and gets the transcript, **speaker labels** and **word-level timestamps**.
3. **Convert to Taiwanese Traditional Chinese.** Tests showed that transcripts of real Taiwanese Mandarin come back almost entirely in Simplified Chinese. Every transcript therefore goes through **OpenCC `s2twp`**, which converts it to Traditional Chinese with Taiwan-specific vocabulary (软件→軟體, 信息→資訊, 服务器→伺服器). The model's original text is kept.
4. **Summarize.** A second call to `gemini-3.5-flash-lite` produces structured minutes: title, overview, key points, decisions, action items (owner and due date), and open questions.
5. **Review and export.** Click a paragraph to play from that point. Rename or merge speakers, search the full text (in Traditional or the original Simplified), edit text, and export or copy Markdown.

There is **no intermediary server**. The app talks directly to `generativelanguage.googleapis.com`, and your API key stays in the Apple Keychain on your device.

## Features

| Feature | Details |
|---|---|
| 🎙️ Recording | AAC m4a in three presets (standard 44.1 kHz, high quality 48 kHz, compact 16 kHz), live waveform, pause and resume. On iOS, recording continues in the background and resumes after interruptions such as phone calls |
| 📥 Import | File picker, Mac drag-and-drop, and Finder "Open With". Uploads always declare an explicit MIME type (`audio/m4a`, `audio/wav`, `audio/aac`) rather than relying on server-side detection |
| 🗣️ Speaker labels | Up to 8 speakers. Rename, recolor, merge and undo a merge. Speakers that need review are flagged in a banner, with a suggested merge target where one is clear |
| ✂️ 15-minute chunking | Google's speaker labelling only supports recordings of up to 15 minutes. Longer audio is split into 900-second chunks with 30 seconds of overlap. Speaker numbers are reassigned in each chunk, so the app matches speakers across chunks using **timing evidence from the overlap**. Chunking can be turned off in Settings, and the module can be deleted from the codebase entirely |
| 🇹🇼 Traditional conversion | Built-in OpenCC 1.4.2 `s2twp`, implemented in pure Swift with the official dictionaries. Conversion runs **per paragraph** so multi-character words convert correctly. The original text is kept |
| 📚 Custom vocabulary | Up to 1,000 proper nouns, names and product terms to improve recognition, plus optional extra terms per meeting |
| 📝 Summaries | Templates: default, brief, action items only, or a custom prompt. Two rules are always enforced: no fabrication, and output JSON only. Long transcripts are summarized in parts and then merged |
| 🔁 Three ways to re-run | **Re-transcribe** (uploads the audio again), **re-assemble** (re-runs parsing, speaker matching and conversion on the saved raw responses with no API call), and **re-summarize** (calls only the text model) |
| 💾 Local storage | One folder per meeting holding the audio, raw responses, transcript and summary as JSON, written atomically. An interrupted run resumes from the unfinished chunks |
| 💵 Cost estimate | Calculated from the token counts the API returns, multiplied by list prices. **This is an estimate, not your actual bill** |

<p align="center"><img src="docs/images/settings.png" width="60%" alt="Settings"></p>

## Native Mac experience

The Mac app follows Apple's Human Interface Guidelines, so it works the way built-in apps do:

- **Title bar**: click the title to rename a meeting. The subtitle shows the date, duration and estimated cost. The toolbar is customizable (View › Customize Toolbar).
- **Sidebar**: meetings are grouped by Today, Yesterday, Previous 7 Days and This Month. Meetings with speakers that need review show a badge. Press Delete to remove a meeting and ⌘Z to undo.
- **Find bar**: ⌘F searches the transcript (Traditional or original text). ⌘G and ⇧⌘G jump between matches, and Esc closes the bar.
- **Tabbed Settings window** (⌘,): Gemini, Transcription, Vocabulary, Summary, Privacy.
- **System integration**: Dock menu (New Recording, Import Audio), a Dock badge while meetings are processing, a notification when processing finishes in the background, Spotlight search of meeting titles and summaries, the Share menu, and Finder drag-and-drop and Open With.
- Supports Dark Mode, the system accent color, VoiceOver and Reduce Motion.

| Action | Shortcut |
|---|---|
| New recording / Import audio | ⌘N / ⌘O |
| Export / Copy Markdown | ⌘E / ⇧⌘C |
| Transcript / Summary | ⌘1 / ⌘2 |
| Find / Next / Previous | ⌘F / ⌘G / ⇧⌘G |
| Start transcription / Cancel | ⌘R / ⌘. |
| Re-transcribe / Re-assemble / Re-summarize | ⇧⌘R / ⌥⌘R / ⌥⌘S |
| Show original text | ⌃⌘R |
| Play / Pause | ⌥⌘P |
| Back / Forward 15 seconds | ⌥⌘← / ⌥⌘→ |
| Faster / Slower | ⌥⌘] / ⌥⌘[ |
| Move to Trash / Undo | ⌘⌫ (or Delete) / ⌘Z |
| Settings | ⌘, |

## Control iPhone recording from Apple Watch

The iPhone app includes an Apple Watch app. Tap **Start**, **Pause**, **Resume** or **Stop** on the watch, and the recording itself is made with the **iPhone microphone**, which picks up sound better than the watch.

- **Ways to start**: the MeetingNotes app on the watch, Siri ("用會議紀錄開始錄音" to start, "用會議紀錄結束錄音" to stop), the Shortcuts app, or the Action button on Apple Watch Ultra (assigned to one of those shortcuts).
- **After you stop**: the recording is saved as a meeting. Transcription and summarization **start automatically** if all of the following are true: an API key is set, the privacy notice has been accepted, and "Confirm before each upload" is off. You can turn this off in Settings › Privacy › "Automatically transcribe when recording stops on Apple Watch". The watch shows the processing status of the most recent meeting.
- **How they communicate**: WatchConnectivity. Only control commands and status are sent. Audio, transcripts and the API key never go to the watch.
- **Limitation**: iOS does not let an app *start* recording in the background. Open MeetingNotes on the iPhone before you start from the watch. Once recording has started, you can lock the iPhone or switch apps; recording continues, and you can still stop it from the watch. (The Simulator does not enforce this restriction, so the behavior on a real device still needs to be verified.)
- **Installing on real devices**: the watch app must be signed with an **Apple Development** certificate from your Apple Developer account, and your iPhone and Apple Watch must be registered as devices. A Developer ID certificate can only sign Mac apps.

## Security and privacy

- **Your API key is stored only in the Apple Keychain** (`kSecClassGenericPassword`, not synced to iCloud, no shared access group). It is never written to UserDefaults, settings files, logs or exports, and never placed in a URL. It is sent only in the HTTPS header `x-goog-api-key`.
- The `SecretString` type prints `<redacted>` whenever it is described or encoded. Error messages shown to users are scrubbed of anything that looks like `AIza…`.
- **The only data sent to Google** is the audio (or its chunks) and, when summarizing, the transcript text. Every request sets `store:false`, and the temporary file on the Files API is deleted once transcription finishes or is cancelled.
- Settings permanently displays this warning: **use a paid-tier API key for confidential meetings.** Google may use free-tier content to improve its products, and human reviewers may read it. The app **cannot tell** whether your key is free tier or paid tier.
- No analytics, advertising or crash-reporting SDKs. The macOS build runs in the App Sandbox with the Hardened Runtime.
- **This repository contains no real API keys.** All automated tests use mocks and JSON fixtures captured from real API responses. They never read `GEMINI_API_KEY` and never touch the network.

## Install and use

### macOS (Apple Silicon, macOS 14+)

Build from source (see below), or run `scripts/build_macos_release.sh` to produce a signed and notarized `dist/MeetingNotes.app`, then drag it into Applications.

### First run

1. Create a Gemini API key in [Google AI Studio](https://aistudio.google.com/apikey). For confidential meetings, use a project with billing enabled.
2. Open the app, go to Settings (Mac: <kbd>⌘</kbd><kbd>,</kbd>; iPhone/iPad: the gear icon), paste your key, then tap **Save** and **Test connection**.
3. On the main screen, choose **New recording** or **Import audio**, then **Start transcription**. The first time, a privacy notice appears; check "I understand" to continue.
4. When processing finishes, switch between the **Transcript** and **Summary** tabs. Click a paragraph to play from there, or click a speaker's name to rename or merge. Use **More** at the top right to export Markdown.

## Build from source

Requirements: Xcode 15.4+ (verified on Xcode 27.2) and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
git clone https://github.com/wenyen-hsu/MeetingNotes.git
cd MeetingNotes
xcodegen generate                 # generates MeetingNotes.xcodeproj from project.yml
open MeetingNotes.xcodeproj
```

From the command line:

```bash
xcodebuild -scheme MeetingNotes -destination 'platform=macOS' build
xcodebuild -scheme MeetingNotes -destination 'generic/platform=iOS Simulator' build
```

`project.yml` signs the macOS build with `Developer ID Application` (team `QSJ2X775UA`). If you fork the project, replace `DEVELOPMENT_TEAM` with your own team ID.

macOS release build (archive, Developer ID export, notarization, stapling):

```bash
scripts/build_macos_release.sh            # requires asc configured with an App Store Connect API key
scripts/build_macos_release.sh --skip-notarize
```

## Tests

```bash
cd Packages/MeetingKit && swift test                                                  # logic layer: 150 tests
xcodebuild test -scheme MeetingNotes -destination 'platform=iOS Simulator,name=iPhone 17'   # UI tests U-01 to U-05
scripts/verify_removability.sh --with-app                                             # proves the chunking module can be deleted
```

Test methods are named after the case IDs in the specification (for example `test_P03_wholeSecondDuration`). The suites cover tolerant JSON parsing (P), OpenCC conversion (O), chunking and cross-chunk speaker matching (C), API request building and retries (G), Keychain and settings (K), paragraph assembly (T), storage and export (L), summarization (S), end-to-end pipeline (I), and UI (U). See [`docs/TRACEABILITY.md`](docs/TRACEABILITY.md) for the full mapping.

## Architecture

```
App/                          SwiftUI (AppComposition.swift is the single composition root; Watch/ holds the iPhone side of the watch bridge)
WatchApp/                     watchOS app (controls iPhone recording; App Intents for Siri and Shortcuts)
Shared/                       message format shared by the iPhone and watch apps
Packages/MeetingKit/Sources/
  MeetingCore/                models, all protocols, settings validation, TranscriptAssembler, passthrough implementations
  AudioCapture/               recording, import, upload MIME decisions, transcoding
  GeminiClient/               request building, Files API, error classification and retries, connection test
  TranscriptParsing/          tolerant JSON parser (UTF-8 byte offsets, "12s" durations, missing speaker field…)
  ChineseConversion/          OpenCC s2twp, degraded fallback, passthrough
  Summarization/              structured summaries via generateContent, fallback path, chunking for long transcripts
  SecretsAndSettings/         Keychain, settings.json
  Persistence/                local JSON storage, Markdown export
  Orchestration/              TranscriptionOrchestrator / MeetingPipeline (depends only on protocols)
  ChunkingAndStitching/       ★ removable: 15-minute chunking and cross-chunk speaker matching
```

```mermaid
flowchart LR
  A[Record / Import] --> B[Chunking<br/>optional]
  B --> C[Files API upload]
  C --> D[gemini-transcribe-1<br/>Interactions API]
  D --> E[Tolerant parsing]
  E --> F[Cross-chunk speaker matching]
  F --> G[Paragraphs + OpenCC s2twp]
  G --> H[gemini-3.5-flash-lite summary]
  H --> I[Local storage / Markdown]
```

SwiftPM enforces the dependency direction: every module depends only on `MeetingCore`, and the main pipeline never imports the chunking module. The app injects it behind `#if canImport(ChunkingAndStitching)`, so if Google lifts the 15-minute limit, deleting the module requires no Swift changes.

## Known limitations

- Chunking and speaker matching for real recordings longer than 15 minutes, with more than 3 speakers, or with overlapping speech have only been tested on synthetic data. They still need on-device acceptance testing ([`docs/DEVICE_ACCEPTANCE.md`](docs/DEVICE_ACCEPTANCE.md)).
- If the network drops after the server has already processed a request, the automatic retry may cause a small duplicate charge.
- An m4a recording in progress may not be recoverable if the app is force-quit.
- macOS UI tests (XCUITest) need UI automation to be authorized in Xcode before they can run.

## Documentation

- [`docs/DECISIONS.md`](docs/DECISIONS.md): design decisions
- [`docs/ENVIRONMENT.md`](docs/ENVIRONMENT.md): development environment and test-run log
- [`docs/TRACEABILITY.md`](docs/TRACEABILITY.md): test evidence → design → tests
- [`docs/REMOVABILITY.md`](docs/REMOVABILITY.md): proof that the chunking module can be removed
- [`docs/DEVICE_ACCEPTANCE.md`](docs/DEVICE_ACCEPTANCE.md): on-device acceptance checklist

## Third-party

- [OpenCC](https://github.com/BYVoid/OpenCC) 1.4.2 dictionaries (Apache License 2.0), in `Packages/MeetingKit/Sources/ChineseConversion/Dictionary/`.
