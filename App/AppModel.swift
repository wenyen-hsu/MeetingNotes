import Foundation
import SwiftUI
import Observation
import MeetingCore
import SecretsAndSettings
import Persistence
import Orchestration
import AudioCapture

enum KeyStatus: Equatable {
    case notSet
    case saved(lastFour: String)
    case unavailable
}

enum DetailTab: String, Hashable { case transcript, summary }

struct FindRequest: Equatable { var serial = 0; var delta = 0 }

struct ProcessingState: Equatable {
    var progress: PipelineProgress
    var errorMessage: String?
    var isRunning: Bool
}

@MainActor
@Observable
final class AppModel {
    var settings: AppSettings
    var settingsIssues: [SettingsIssue] = []
    var keyStatus: KeyStatus = .notSet
    var meetings: [MeetingRecord] = []
    var bundles: [UUID: MeetingBundle] = [:]
    var selectedMeetingID: UUID?
    var processing: [UUID: ProcessingState] = [:]
    var alertMessage: String?
    var connectionResult: ConnectionTestResult?
    var isTestingConnection = false
    var pendingConsentMeetingID: UUID?
    var pendingUploadConfirmationID: UUID?
    var isSettingsReadOnly = false
    // 檢視狀態（選單列「顯示」與尋找列共用）
    var detailTab: DetailTab = .transcript
    var showRawText = false
    var autoScroll = true
    var findBarVisible = false
    var findQuery = ""
    var findRequest = FindRequest()
    var findFocusToken = 0
    var showPrivacyNotice = false
    #if DEBUG
    var useMockTransport: Bool = ProcessInfo.processInfo.environment["MEETINGNOTES_MOCK"] == "1"
    #endif

    let settingsStore: SettingsStore
    let secretStore: KeychainSecretStore
    let store: FileMeetingStore
    private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored lazy var recording = RecordingController(model: self)
    #if os(iOS)
    @ObservationIgnored private var watchBridge: PhoneWatchBridge?
    #endif

    /// UI 測試模式（MEETINGNOTES_UITEST=1）：獨立的暫存資料夾與 Keychain service，並使用 Mock 傳輸
    nonisolated static var isUITest: Bool { ProcessInfo.processInfo.environment["MEETINGNOTES_UITEST"] == "1" }

    init(root: URL = AppModel.isUITest ? FileManager.default.temporaryDirectory.appendingPathComponent("uitest-\(UUID().uuidString)") : FileMeetingStore.defaultRoot()) {
        settingsStore = SettingsStore(fileURL: root.appendingPathComponent("settings.json"))
        secretStore = KeychainSecretStore(service: KeychainSecretStore.defaultService() + (AppModel.isUITest ? ".uitest" : ""))
        store = FileMeetingStore(root: root)
        settings = settingsStore.load()
        isSettingsReadOnly = settingsStore.isReadOnly
        #if DEBUG
        if AppModel.isUITest { useMockTransport = true; try? secretStore.delete() }
        #endif
        seedKeyFromEnvironmentIfNeeded()
        refreshKeyStatus()
        store.emptyTrash()
        Task { await refresh(); SystemIntegration.reindex(bundles: Array(bundles.values)); pushWatchState() }
        #if os(iOS)
        if !AppModel.isUITest {
            watchBridge = PhoneWatchBridge(model: self)
            recording.onChange = { [weak self] in self?.pushWatchState() }
        }
        #endif
    }

    var useMock: Bool {
        #if DEBUG
        return useMockTransport
        #else
        return false
        #endif
    }

    // MARK: Key

    /// 開發者便利：以環境變數一次性匯入 Key 到 Keychain（之後由使用者在設定頁管理）
    private func seedKeyFromEnvironmentIfNeeded() {
        guard let seed = ProcessInfo.processInfo.environment["MEETINGNOTES_SEED_GEMINI_API_KEY"], !seed.isEmpty,
              (try? secretStore.load()) == nil else { return }
        try? secretStore.save(SecretString(seed))
    }

    func refreshKeyStatus() {
        do {
            if let k = try secretStore.load(), !k.isEmpty { keyStatus = .saved(lastFour: k.lastFour) } else { keyStatus = .notSet }
        } catch { keyStatus = .unavailable }
    }

    var hasKey: Bool { if case .saved = keyStatus { return true }; return useMock }

    func saveKey(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do { try secretStore.save(SecretString(trimmed)); connectionResult = nil }
        catch { alertMessage = "無法寫入 Keychain，Key 未儲存" }
        refreshKeyStatus()
    }

    func deleteKey() {
        try? secretStore.delete()
        connectionResult = nil
        refreshKeyStatus()
    }

    func revealKey() -> String? { try? secretStore.load()?.withUnsafeValue { $0 } }

    var keyProvider: any APIKeyProviding {
        #if DEBUG
        if useMockTransport { return StaticKeyProvider(SecretString("mock-key")) }
        #endif
        return SecretStoreKeyProvider(store: secretStore)
    }

    var redactor: Redactor { Redactor(knownSecrets: [(try? secretStore.load()) ?? nil].compactMap { $0 }) }

    func testConnection() async {
        isTestingConnection = true
        connectionResult = await AppComposition.transcriptionService(keyProvider: keyProvider, useMock: useMock).testConnection(modelID: settings.sttModelID)
        isTestingConnection = false
    }

    // MARK: Settings

    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        var s = settings
        mutate(&s)
        do {
            let (saved, issues) = try settingsStore.save(s)
            settings = saved
            settingsIssues = issues
        } catch let SettingsStoreError.invalid(issues) {
            settingsIssues = issues
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    // MARK: Meetings

    var pipeline: MeetingPipeline { AppComposition.pipeline(settings: settings, store: store, keyProvider: keyProvider, useMock: useMock) }

    func refresh() async {
        meetings = (try? await store.list()) ?? []
        for m in meetings where bundles[m.id] == nil || bundles[m.id]?.record != m {
            bundles[m.id] = try? await store.load(id: m.id)
        }
        let ids = Set(meetings.map(\.id))
        bundles = bundles.filter { ids.contains($0.key) }
    }

    func reload(_ id: UUID) async {
        if let b = try? await store.load(id: id) {
            bundles[id] = b
            if let i = meetings.firstIndex(where: { $0.id == id }) { meetings[i] = b.record } else { await refresh() }
        }
    }

    func bundle(_ id: UUID?) -> MeetingBundle? { id.flatMap { bundles[$0] } }

    func filteredMeetings(_ query: String) -> [MeetingRecord] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return meetings }
        return meetings.filter { m in
            if m.title.localizedCaseInsensitiveContains(q) { return true }
            guard let t = bundles[m.id]?.transcript else { return false }
            return t.segments.contains { $0.text.localizedCaseInsensitiveContains(q) || $0.rawText.localizedCaseInsensitiveContains(q) }
        }
    }

    func createMeeting(from url: URL, source: AudioSource, title: String? = nil) async -> UUID? {
        let id = UUID()
        do {
            var asset = try await AudioImporter().importFile(at: url, into: store.meetingDirectory(id: id))
            asset.source = source
            let record = MeetingRecord(id: id, title: title, audio: asset)
            try await store.saveRecord(record)
            await refresh()
            selectedMeetingID = id
            return id
        } catch {
            try? await store.delete(id: id)
            alertMessage = (error as? LocalizedError)?.errorDescription ?? "匯入失敗"
            return nil
        }
    }

    func updateRecord(_ id: UUID, _ mutate: (inout MeetingRecord) -> Void) async {
        guard var b = bundles[id] else { return }
        mutate(&b.record)
        do { try await store.saveRecord(b.record) } catch { alertMessage = error.localizedDescription }
        await reload(id)
    }

    func estimate(for record: MeetingRecord) -> (cost: Double, chunks: Int) { pipeline.estimateCost(record: record, settings: settings) }

    /// 「開始處理」：檢查 Key、首次同意、每次上傳確認
    func requestProcessing(_ id: UUID, confirmed: Bool = false) {
        guard hasKey else { alertMessage = "請先到設定填入 Gemini API Key"; return }
        guard settings.hasAcknowledgedPrivacyNotice else { pendingConsentMeetingID = id; return }
        if settings.confirmBeforeEachUpload && !confirmed { pendingUploadConfirmationID = id; return }
        startProcessing(id)
    }

    func acknowledgePrivacy() {
        updateSettings { $0.hasAcknowledgedPrivacyNotice = true }
        if let id = pendingConsentMeetingID { pendingConsentMeetingID = nil; requestProcessing(id) }
    }

    func startProcessing(_ id: UUID, retranscribe: Bool = false) {
        guard tasks[id] == nil else { return }
        let pipeline = self.pipeline
        let settings = self.settings
        processing[id] = ProcessingState(progress: PipelineProgress(stage: .queued), errorMessage: nil, isRunning: true)
        SystemIntegration.requestNotificationPermissionIfNeeded()
        defer { SystemIntegration.updateDockBadge(processingCount: tasks.count) }
        tasks[id] = Task { [weak self] in
            let report: @Sendable (PipelineProgress) -> Void = { p in Task { @MainActor in self?.processing[id]?.progress = p } }
            do {
                if retranscribe { try await pipeline.retranscribe(meetingID: id, settings: settings, progress: report) }
                else { try await pipeline.process(meetingID: id, settings: settings, progress: report) }
                self?.processing[id]?.isRunning = false
            } catch is CancellationError {
                self?.processing[id]?.isRunning = false
            } catch {
                self?.processing[id]?.isRunning = false
                self?.processing[id]?.errorMessage = self?.redactor.redact((error as? LocalizedError)?.errorDescription ?? "\(error)")
            }
            self?.tasks[id] = nil
            SystemIntegration.updateDockBadge(processingCount: self?.tasks.count ?? 0)
            await self?.reload(id)
            if let b = self?.bundles[id] { SystemIntegration.index(b); SystemIntegration.notifyFinished(b) }
            self?.pushWatchState()
            if case .completed = self?.bundles[id]?.record.status { self?.processing[id] = nil }
        }
    }

    func cancelProcessing(_ id: UUID) { tasks[id]?.cancel() }

    func isProcessing(_ id: UUID) -> Bool { tasks[id] != nil }

    func reassemble(_ id: UUID) async {
        do { _ = try await pipeline.reassemble(meetingID: id, settings: settings) } catch { alertMessage = redactor.redact(error.localizedDescription) }
        await reload(id)
    }

    var resummarizingIDs: Set<UUID> = []
    func resummarize(_ id: UUID, templateID: String? = nil) async {
        if let t = templateID { updateSettings { $0.summaryTemplateID = t } }
        resummarizingIDs.insert(id)
        do { _ = try await pipeline.resummarize(meetingID: id, settings: settings) }
        catch { alertMessage = redactor.redact((error as? LocalizedError)?.errorDescription ?? "\(error)") }
        resummarizingIDs.remove(id)
        await reload(id)
    }

    func saveTranscript(_ id: UUID, _ transcript: TranscriptDocument) async {
        do { try await store.saveTranscript(transcript, meetingID: id) } catch { alertMessage = error.localizedDescription }
        await reload(id)
    }

    func saveSummary(_ id: UUID, _ summary: MeetingSummary) async {
        do { try await store.saveSummary(summary, meetingID: id) } catch { alertMessage = error.localizedDescription }
        await reload(id)
    }

    func delete(_ id: UUID) async {
        cancelProcessing(id)
        try? await store.delete(id: id)
        if selectedMeetingID == id { selectedMeetingID = nil }
        bundles[id] = nil
        await refresh()
    }

    /// 把錄音與最近一場會議狀態推送到 Apple Watch
    func pushWatchState() {
        #if os(iOS)
        watchBridge?.pushState()
        #endif
    }

    // MARK: 尋找列

    func showFindBar() { detailTab = .transcript; findBarVisible = true; findFocusToken += 1 }
    func hideFindBar() { findBarVisible = false; findQuery = "" }
    func findStep(_ delta: Int) { findRequest = FindRequest(serial: findRequest.serial + 1, delta: delta) }

    // MARK: 刪除（移到垃圾桶，可用 ⌘Z 復原）

    func trash(_ id: UUID) async -> Bool {
        cancelProcessing(id)
        do { try store.moveToTrash(id: id) } catch { alertMessage = "無法刪除：\(error.localizedDescription)"; return false }
        if selectedMeetingID == id { selectedMeetingID = nil }
        bundles[id] = nil
        SystemIntegration.removeFromIndex(id)
        await refresh()
        return true
    }

    func restore(_ id: UUID) async {
        do { try store.restoreFromTrash(id: id) } catch { alertMessage = "無法復原：\(error.localizedDescription)"; return }
        await refresh()
        selectedMeetingID = id
        if let b = bundles[id] { SystemIntegration.index(b) }
    }

    func markdown(_ id: UUID) async -> String? { try? await store.exportMarkdown(id: id, options: MarkdownExportOptions()) }

    func audioURL(_ record: MeetingRecord) -> URL { store.meetingDirectory(id: record.id).appendingPathComponent(record.audio.relativePath) }

    func recordingURL(for id: UUID) -> URL { store.meetingDirectory(id: id).appendingPathComponent("audio/original.m4a") }
    var recordingMarkerURL: URL { store.root.appendingPathComponent("recording.inprogress") }

    /// 錄音完成：建立會議記錄
    func finishRecording(id: UUID, url: URL, title: String?, extraVocabulary: [String]) async {
        do {
            let meta = try await AudioMetadataReader.read(url)
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            let asset = AudioAsset(relativePath: "audio/original.m4a", originalFilename: url.lastPathComponent, container: "m4a",
                                   durationSeconds: meta.durationSeconds, byteCount: size, sampleRate: meta.sampleRate, channels: meta.channels, source: .recorded)
            let t = title?.trimmingCharacters(in: .whitespaces)
            try await store.saveRecord(MeetingRecord(id: id, title: (t?.isEmpty ?? true) ? nil : t, audio: asset,
                                                     extraVocabulary: VocabularyNormalizer.normalize(extraVocabulary).words))
            await refresh()
            selectedMeetingID = id
        } catch {
            alertMessage = "錄音檔無法讀取：\(error.localizedDescription)"
        }
    }

    /// 崩潰保護：啟動時發現未完成錄音
    func unfinishedRecording() -> URL? {
        guard let d = try? Data(contentsOf: recordingMarkerURL) else { return nil }
        _ = d
        return recordingMarkerURL
    }

    #if DEBUG
    /// D-12：建立示範會議（產生一段音檔，以 Mock 回應處理）
    func createDemoMeeting() async {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("demo-\(UUID().uuidString).m4a")
        do {
            try DemoAudio.write(to: tmp, seconds: 18)
            if let id = await createMeeting(from: tmp, source: .imported, title: "示範會議（Mock）") {
                useMockTransport = true
                updateSettings { $0.hasAcknowledgedPrivacyNotice = true }
                startProcessing(id)
            }
        } catch { alertMessage = "無法建立示範音檔：\(error.localizedDescription)" }
    }
    #endif
}

#if DEBUG
import AVFoundation
enum DemoAudio {
    static func write(to url: URL, seconds: Double) throws {
        let sr = 44_100.0
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sr, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000])
        let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
        for s in 0..<Int(seconds) {
            let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sr))!
            buf.frameLength = AVAudioFrameCount(sr)
            for i in 0..<Int(sr) { buf.floatChannelData![0][i] = Float(sin(2 * .pi * Double(220 + s * 20) * Double(i) / sr) * 0.2) }
            try file.write(from: buf)
        }
    }
}
#endif
