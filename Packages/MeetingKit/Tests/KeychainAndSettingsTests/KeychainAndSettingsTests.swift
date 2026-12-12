import XCTest
import Security
import MeetingCore
@testable import SecretsAndSettings
import GeminiClient
import TranscriptParsing
import ChineseConversion
import Orchestration
import Persistence
import Summarization
import MeetingKitTestSupport

final class KeychainAndSettingsTests: XCTestCase {
    let fakeKey = "AIzaSyK" + "eyForTests_0123456789abcdefghijklm"
    var store: KeychainSecretStore!

    override func setUp() { store = KeychainSecretStore(service: "tests.\(UUID().uuidString)") }
    override func tearDown() { try? store.delete() }

    func test_K01_saveLoadDelete() throws {
        try store.save(SecretString("abc123"))
        XCTAssertEqual(try store.load()?.withUnsafeValue { $0 }, "abc123")
        try store.delete()
        XCTAssertNil(try store.load())
    }

    func test_K02_overwrite() throws {
        try store.save(SecretString("one")); try store.save(SecretString("two"))
        XCTAssertEqual(try store.load()?.withUnsafeValue { $0 }, "two")
        XCTAssertEqual(store.attributes().count, 1)
    }

    func test_K03_missingReturnsNil() throws { XCTAssertNil(try store.load()) }

    func test_K04_itemAttributes() throws {
        try store.save(SecretString("v"))
        let attrs = store.attributes()
        XCTAssertEqual(attrs.count, 1)
        let a = attrs[0]
        XCTAssertEqual(a[kSecAttrService as String] as? String, store.service)
        XCTAssertEqual(a[kSecAttrAccount as String] as? String, "default")
        let sync = a[kSecAttrSynchronizable as String]
        XCTAssertTrue(sync == nil || (sync as? Bool) == false || (sync as? NSNumber)?.boolValue == false)
        if store.backend == .dataProtection {
            XCTAssertEqual(a[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlock as String)
        } else {
            print("K-04: macOS 命令列環境使用檔案型鑰匙圈（無 Data Protection entitlement），略過 kSecAttrAccessible 斷言（見 docs/ENVIRONMENT.md R-10）")
        }
        XCTAssertEqual(KeychainSecretStore.defaultService(bundleIdentifier: "com.example.app"), "com.example.app.gemini-api-key")
    }

    func test_K05_keyNotInUserDefaultsOrSettings() throws {
        try store.save(SecretString(fakeKey))
        let dir = Fixtures.tempDirectory()
        let settings = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        var s = AppSettings(); s.hasAcknowledgedPrivacyNotice = true
        try settings.save(s)
        let dump = "\(UserDefaults.standard.dictionaryRepresentation())" + (try String(contentsOf: settings.fileURL, encoding: .utf8))
        XCTAssertFalse(dump.contains(fakeKey)); XCTAssertFalse(dump.contains(String(fakeKey.suffix(8))))
    }

    func runMockPipeline(root: URL, failSummary: Bool = false, log: any LogSink = NullLogSink(), errorBody: Data? = nil) async throws -> (MeetingRecord, FileMeetingStore, GeminiMockServer) {
        let server = GeminiMockServer()
        if let errorBody { server.enqueueTranscription(errorBody, status: 400) }
        else { server.enqueueTranscription(Fixtures.data("FX-1_multispeaker.json")) }
        if failSummary { server.enqueueSummary(.response(HTTPResponse(statusCode: 403, body: Data("{\"error\":{\"message\":\"bad key \(fakeKey)\"}}".utf8)))) }
        else { server.enqueueSummary(json: #"{"title":"機密標題","overview":"摘要","keyPoints":[],"decisions":[],"actionItems":[],"openQuestions":[]}"#) }
        let mstore = FileMeetingStore(root: root)
        let record = try await makeTestMeeting(store: mstore, duration: 30, title: "機密會議ABC")
        let key = StaticKeyProvider(SecretString(fakeKey))
        let client = GeminiTranscribeClient(transport: server.transport, keyProvider: key, retryPolicy: .noJitter, sleeper: RecordingSleeper(), log: log)
        let orch = TranscriptionOrchestrator(segmentation: PassthroughSegmentationStrategy(), alignment: SingleChunkAlignmentEngine(), transcription: client,
                                             parser: TranscriptParser(), converter: OpenCCConverter.shared!, store: mstore, log: log)
        let summ = MeetingSummaryClient(transport: GeminiAuthenticatedTransport(transport: server.transport, keyProvider: key, retryPolicy: .noJitter, sleeper: RecordingSleeper(), log: log))
        let pipeline = MeetingPipeline(store: mstore, orchestrator: orch, summarizer: summ, keyProvider: key)
        var s = AppSettings(); s.hasAcknowledgedPrivacyNotice = true
        _ = try? await pipeline.process(meetingID: record.id, settings: s)
        return (try await mstore.load(id: record.id).record, mstore, server)
    }

    func scan(_ root: URL) -> String {
        var all = ""
        for case let f as URL in FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)! {
            if let d = try? Data(contentsOf: f) { all += String(decoding: d, as: UTF8.self) }
        }
        return all
    }

    func test_K06_noKeyInAnyFile() async throws {
        let root = Fixtures.tempDirectory()
        let (record, mstore, _) = try await runMockPipeline(root: root)
        let md = try await mstore.exportMarkdown(id: record.id, options: MarkdownExportOptions())
        let all = scan(root) + md
        XCTAssertFalse(all.contains(fakeKey))
        XCTAssertNil(all.range(of: "AIza[0-9A-Za-z_-]{20,}", options: .regularExpression))
        XCTAssertFalse(all.contains(GeminiRequestBuilder.apiKeyHeaderName))
        XCTAssertEqual(record.status, .completed)
    }

    func test_K07_secretStringRedaction() throws {
        let s = SecretString(fakeKey)
        var dumped = ""; dump(s, to: &dumped)
        let encoded = String(data: try JSONEncoder().encode(["k": s]), encoding: .utf8)!
        for out in [s.description, s.debugDescription, String(describing: s), String(reflecting: s), dumped, encoded] {
            XCTAssertFalse(out.contains(fakeKey), out)
        }
        XCTAssertEqual(s.description, "<redacted>")
        XCTAssertTrue(encoded.contains("<redacted>"))
    }

    func test_K08_logsContainNoSecretsOrContent() async throws {
        let log = RecordingLogSink()
        _ = try await runMockPipeline(root: Fixtures.tempDirectory(), log: log)
        _ = try await runMockPipeline(root: Fixtures.tempDirectory(), failSummary: true, log: log)
        let text = log.rendered
        XCTAssertFalse(text.isEmpty)
        for forbidden in [fakeKey, GeminiRequestBuilder.apiKeyHeaderName, "機密會議ABC", "当我", "以架", "Content-Type", "{"] {
            XCTAssertFalse(text.contains(forbidden), forbidden)
        }
    }

    func test_K09_errorMessagesRedacted() async throws {
        let body = Data("{\"error\":{\"message\":\"invalid key \(fakeKey)\",\"code\":\"invalid_request\"}}".utf8)
        let (record, _, _) = try await runMockPipeline(root: Fixtures.tempDirectory(), errorBody: body)
        guard case let .failed(_, message) = record.status else { return XCTFail("\(record.status)") }
        XCTAssertFalse(message.contains(fakeKey)); XCTAssertTrue(message.contains("***"))
        let (r2, _, _) = try await runMockPipeline(root: Fixtures.tempDirectory(), failSummary: true)
        guard case let .failed(stage, m2) = r2.status else { return XCTFail() }
        XCTAssertEqual(stage, .summarizing); XCTAssertFalse(m2.contains(fakeKey))
    }

    func test_K10_settingsRoundTrip() throws {
        let url = Fixtures.tempDirectory().appendingPathComponent("settings.json")
        var s = AppSettings()
        s.chunking = ChunkingConfig(enableChunking: false, chunkDurationSeconds: 600, chunkOverlapSeconds: 45)
        s.sttModelID = "gemini-transcribe-2"; s.summaryModelID = "gemini-3.8-flash"
        s.customVocabulary = ["蓋瑞太太", "RAG", "Google Drive"]; s.enableOpenCCS2TWP = false
        s.recordingPresetKind = .highQuality; s.useZhTWHint = true; s.summaryTemplateID = "brief"; s.customSummaryPrompt = "x"
        s.keepChunkFilesAfterProcessing = true; s.confirmBeforeEachUpload = true; s.estimatedUSDPerAudioMinute = 0.004
        try SettingsStore(fileURL: url).save(s)
        XCTAssertEqual(SettingsStore(fileURL: url).load(), s)
    }

    func test_K11_defaults() {
        let s = SettingsStore(fileURL: Fixtures.tempDirectory().appendingPathComponent("none.json")).load()
        XCTAssertTrue(s.chunking.enableChunking); XCTAssertEqual(s.chunking.chunkDurationSeconds, 900); XCTAssertEqual(s.chunking.chunkOverlapSeconds, 30)
        XCTAssertEqual(s.sttModelID, "gemini-transcribe-1"); XCTAssertEqual(s.summaryModelID, "gemini-3.5-flash-lite")
        XCTAssertTrue(s.enableOpenCCS2TWP); XCTAssertNil(s.languageCodes); XCTAssertFalse(s.useZhTWHint)
        XCTAssertEqual(s.estimatedUSDPerAudioMinute, 0.0036)
    }

    func test_K12_validationRejectsBadModelIDs() {
        let store = SettingsStore(fileURL: Fixtures.tempDirectory().appendingPathComponent("s.json"))
        for bad in ["", "has space", "a/b", String(repeating: "a", count: 65)] {
            var s = AppSettings(); s.sttModelID = bad
            XCTAssertThrowsError(try store.save(s), bad) { e in
                guard case let SettingsStoreError.invalid(issues) = e else { return XCTFail() }
                XCTAssertTrue(issues.contains { if case .invalidModelID = $0 { return true }; return false })
            }
        }
        var s = AppSettings(); s.languageCodes = ["cmn-Hans-CN"]
        XCTAssertThrowsError(try store.save(s))
        var ok = AppSettings(); ok.chunking.chunkOverlapSeconds = 5
        let (saved, issues) = try! store.save(ok)
        XCTAssertEqual(saved.chunking.chunkOverlapSeconds, 10); XCTAssertTrue(issues.contains(.warnLowOverlap))
    }

    func test_K13_vocabularyLimit() {
        var list = (0..<1000).map { "w\($0)" }
        XCTAssertEqual(VocabularyNormalizer.add("w1000", to: &list), .vocabularyFull)
        XCTAssertEqual(list.count, 1000)
        var pasted: [String] = []
        let (added, dropped) = VocabularyNormalizer.paste((0..<1200).map { "p\($0)" }.joined(separator: "\n") + "\np1\n\n", into: &pasted)
        XCTAssertEqual(added, 1000); XCTAssertEqual(dropped, 200); XCTAssertEqual(pasted.first, "p0")
    }

    func test_K14_paidTierWarningVerbatim() {
        let expected = """
        ⚠️ 機密會議請使用付費層（Paid Tier）API Key。
        免費層（Free Tier）上傳的內容可能被 Google 用於改進產品，並可能由人工審閱。
        本 App 無法判斷你的 Key 屬於免費層或付費層，請自行確認你的 Google Cloud 專案已啟用計費。
        """
        XCTAssertEqual(PaidTierWarning.text, expected)
        XCTAssertFalse(PaidTierWarning.text.contains("已偵測為"))
        XCTAssertEqual(PaidTierWarning.termsURL.absoluteString, "https://ai.google.dev/gemini-api/terms")
    }

    func test_K15_keychainUnavailableNoFallback() throws {
        for status in [errSecInteractionNotAllowed, errSecNotAvailable] {
            store.simulatedFailure = status
            XCTAssertThrowsError(try store.load()) { XCTAssertEqual($0 as? SecretStoreError, .unavailable(OSStatusCode: status)) }
            XCTAssertThrowsError(try store.save(SecretString(fakeKey)))
        }
        XCTAssertFalse("\(UserDefaults.standard.dictionaryRepresentation())".contains(fakeKey))
    }

    func test_K16_newerSettingsSchemaReadOnly() throws {
        let url = Fixtures.tempDirectory().appendingPathComponent("settings.json")
        let original = #"{"schemaVersion":99,"futureField":true,"sttModelID":"future-model"}"#
        try original.write(to: url, atomically: true, encoding: .utf8)
        let store = SettingsStore(fileURL: url)
        let s = store.load()
        XCTAssertTrue(store.isReadOnly)
        XCTAssertEqual(s.sttModelID, "future-model"); XCTAssertEqual(s.chunking.chunkDurationSeconds, 900)
        XCTAssertThrowsError(try store.save(AppSettings()))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), original)
    }

    func test_K17_privacyFlags() async throws {
        var s = AppSettings()
        XCTAssertFalse(s.canStartTranscription)
        s.hasAcknowledgedPrivacyNotice = true
        XCTAssertTrue(s.canStartTranscription)
        XCTAssertFalse(AppSettings().confirmBeforeEachUpload)
        let url = Fixtures.tempDirectory().appendingPathComponent("s.json")
        s.confirmBeforeEachUpload = true
        try SettingsStore(fileURL: url).save(s)
        XCTAssertTrue(SettingsStore(fileURL: url).load().confirmBeforeEachUpload)
        let mstore = FileMeetingStore(root: Fixtures.tempDirectory())
        let rec = try await makeTestMeeting(store: mstore, duration: 10)
        let orch = TranscriptionOrchestrator(segmentation: PassthroughSegmentationStrategy(), alignment: SingleChunkAlignmentEngine(), transcription: GeminiTranscribeClient(transport: MockHTTPTransport(), keyProvider: StaticKeyProvider(nil)), parser: TranscriptParser(), converter: PassthroughConverter(), store: mstore)
        let p = MeetingPipeline(store: mstore, orchestrator: orch, summarizer: MeetingSummaryClient(transport: GeminiAuthenticatedTransport(transport: MockHTTPTransport(), keyProvider: StaticKeyProvider(nil))), keyProvider: StaticKeyProvider(SecretString("k")))
        do { _ = try await p.process(meetingID: rec.id, settings: AppSettings()); XCTFail() } catch { XCTAssertEqual(error as? PipelineError, .privacyNotAcknowledged) }
    }
}
