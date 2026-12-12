import XCTest
import MeetingCore
import Orchestration
import GeminiClient
import TranscriptParsing
import ChineseConversion
import Summarization
import Persistence
import AudioCapture
import MeetingKitTestSupport

/// 固定切成 N 段的測試替身（不依賴 ChunkingAndStitching）
struct FixedPlanSegmentation: AudioSegmentationStrategy {
    let plans: [ChunkPlan]
    func plan(totalDurationSeconds: Double, config: ChunkingConfig) -> [ChunkPlan] { plans }
    func export(_ plan: ChunkPlan, from source: AudioAsset, sourceURL: URL, to directory: URL) async throws -> AudioChunkFile {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let u = directory.appendingPathComponent(String(format: "chunk-%03d.m4a", plan.index))
        try Data(repeating: 2, count: 64).write(to: u)
        return AudioChunkFile(plan: plan, fileURL: u, uploadFormat: .m4a)
    }
}

final class RecordingAlignment: SpeakerAlignmentEngine, @unchecked Sendable {
    var calls = 0
    func stitch(chunks: [ParsedChunkTranscript], plans: [ChunkPlan], config: AlignmentConfig) -> StitchResult {
        calls += 1
        let words = chunks.flatMap(\.words).map { var w = $0; w.globalSpeakerID = "G7"; return w }
        return StitchResult(words: words, speakers: [SpeakerProfile(id: "G7", displayName: "替身講者")], chunkReports: [], warnings: [])
    }
}

final class PipelineIntegrationTests: XCTestCase {
    let summaryJSON = #"{"title":"会议总结","overview":"讨论软件","keyPoints":["网络"],"decisions":[],"actionItems":[],"openQuestions":[]}"#
    let key = StaticKeyProvider(SecretString("k-test"))

    func env(segmentation: any AudioSegmentationStrategy = PassthroughSegmentationStrategy(), alignment: any SpeakerAlignmentEngine = SingleChunkAlignmentEngine(),
             root: URL? = nil, server: GeminiMockServer = GeminiMockServer()) -> (MeetingPipeline, FileMeetingStore, GeminiMockServer) {
        let store = FileMeetingStore(root: root ?? Fixtures.tempDirectory())
        let client = GeminiTranscribeClient(transport: server.transport, keyProvider: key, retryPolicy: .noJitter, sleeper: RecordingSleeper())
        let orch = TranscriptionOrchestrator(segmentation: segmentation, alignment: alignment, transcription: client, parser: TranscriptParser(),
                                             converter: OpenCCConverter.shared!, store: store)
        let summ = MeetingSummaryClient(transport: GeminiAuthenticatedTransport(transport: server.transport, keyProvider: key, retryPolicy: .noJitter, sleeper: RecordingSleeper()))
        return (MeetingPipeline(store: store, orchestrator: orch, summarizer: summ, keyProvider: key), store, server)
    }

    var settings: AppSettings { var s = AppSettings(); s.hasAcknowledgedPrivacyNotice = true; return s }

    static func meetingResponse(_ start: Double, _ end: Double, swapped: Bool = false) -> Data {
        let turns = stride(from: start, to: end - 10, by: 10).enumerated().map { i, t in
            SyntheticMeetingBuilder.Turn(i % 2 == 0 ? "X" : "Y", t, t + 8, "我们的软件在服务器上运行网络")
        }
        let map: [String: String?] = swapped ? ["X": "spk:1", "Y": "spk:0"] : ["X": "spk:0", "Y": "spk:1"]
        return SyntheticMeetingBuilder(turns: turns).response(window: .init(start, end, labelMap: map))
    }

    func test_I01_singleChunkEndToEnd() async throws {
        let (p, store, server) = env()
        server.enqueueTranscription(Self.meetingResponse(0, 120))
        server.enqueueSummary(json: summaryJSON)
        let rec = try await makeTestMeeting(store: store, duration: 120)
        let b = try await p.process(meetingID: rec.id, settings: settings)
        let t = b.transcript!
        XCTAssertFalse(t.segments.isEmpty)
        XCTAssertTrue(t.segments[0].text.contains("軟體")); XCTAssertTrue(t.segments[0].text.contains("伺服器"))
        XCTAssertEqual(t.conversion, "opencc-s2twp")
        XCTAssertEqual(b.summary?.title, "會議總結"); XCTAssertEqual(b.summary?.overview, "討論軟體")
        XCTAssertEqual(b.record.status, .completed)
        XCTAssertEqual(server.requests(matching: "/v1beta/files/", method: "DELETE").count, 1)
    }

    func test_I03_retryOnlyFailedChunk() async throws {
        let plans = [ChunkPlan(index: 0, startSeconds: 0, endSeconds: 900, isWholeFile: false), ChunkPlan(index: 1, startSeconds: 870, endSeconds: 1770, isWholeFile: false),
                     ChunkPlan(index: 2, startSeconds: 1740, endSeconds: 1800, isWholeFile: false)]
        let (p, store, server) = env(segmentation: FixedPlanSegmentation(plans: plans))
        server.enqueueTranscription(Self.meetingResponse(0, 900))
        for _ in 0..<4 { server.enqueueTranscription(Data(), status: 500) }
        let rec = try await makeTestMeeting(store: store, duration: 1800)
        do { try await p.process(meetingID: rec.id, settings: settings); XCTFail() } catch {
            guard case let PipelineError.chunkFailed(stage, idx, _) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(stage, .transcribing); XCTAssertEqual(idx, 1)
        }
        let failed = try await store.load(id: rec.id).record.status
        guard case .failed(.transcribing, _) = failed else { return XCTFail("\(failed)") }
        let keys = try await store.loadRawResponses(meetingID: rec.id).keys.sorted()
        XCTAssertEqual(keys, [0])
        server.enqueueTranscription(Self.meetingResponse(870, 1770, swapped: true))
        server.enqueueTranscription(Self.meetingResponse(1740, 1800))
        server.enqueueSummary(json: summaryJSON)
        let b = try await p.process(meetingID: rec.id, settings: settings)
        XCTAssertEqual(b.record.status, .completed)
        let names = server.requests(matching: "/upload/v1beta/files").map { String(data: $0.body!, encoding: .utf8)! }
        XCTAssertEqual(names.filter { $0.contains("chunk-000") }.count, 1)
        XCTAssertEqual(names.filter { $0.contains("chunk-001") }.count, 2)
        XCTAssertEqual(server.transcriptionCalls, 1 + 4 + 2)
        XCTAssertEqual(names.filter { $0.contains("chunk-002") }.count, 1)
    }

    func test_I04_cancelDeletesUploadedFiles() async throws {
        let plans = [ChunkPlan(index: 0, startSeconds: 0, endSeconds: 60, isWholeFile: false), ChunkPlan(index: 1, startSeconds: 50, endSeconds: 120, isWholeFile: false)]
        let (p, store, server) = env(segmentation: FixedPlanSegmentation(plans: plans))
        server.enqueueTranscription(Self.meetingResponse(0, 60))
        server.enqueueTranscription(step: .delayed(seconds: 10, HTTPResponse(statusCode: 200, body: Self.meetingResponse(50, 120))))
        let rec = try await makeTestMeeting(store: store, duration: 120)
        let s = settings
        let task = Task { try await p.process(meetingID: rec.id, settings: s) }
        for _ in 0..<100 where server.transcriptionCalls < 2 { try await Task.sleep(nanoseconds: 20_000_000) }
        task.cancel()
        do { _ = try await task.value; XCTFail() } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertEqual(server.requests(matching: "/v1beta/files/f2", method: "DELETE").count, 1)
        let status = try await store.load(id: rec.id).record.status
        XCTAssertEqual(status, .cancelled)
        let keys = try await store.loadRawResponses(meetingID: rec.id).keys.sorted()
        XCTAssertEqual(keys, [0])
    }

    func test_I05_resumeAfterRestart() async throws {
        let plans = [ChunkPlan(index: 0, startSeconds: 0, endSeconds: 60, isWholeFile: false), ChunkPlan(index: 1, startSeconds: 50, endSeconds: 120, isWholeFile: false)]
        let root = Fixtures.tempDirectory()
        let (p1, store1, s1) = env(segmentation: FixedPlanSegmentation(plans: plans), root: root)
        s1.enqueueTranscription(Self.meetingResponse(0, 60))
        for _ in 0..<4 { s1.enqueueTranscription(Data(), status: 503) }
        let rec = try await makeTestMeeting(store: store1, duration: 120)
        _ = try? await p1.process(meetingID: rec.id, settings: settings)
        // 「App 重啟」：重新建立 store、orchestrator、mock
        let (p2, _, s2) = env(segmentation: FixedPlanSegmentation(plans: plans), root: root)
        s2.enqueueTranscription(Self.meetingResponse(50, 120))
        s2.enqueueSummary(json: summaryJSON)
        let b = try await p2.process(meetingID: rec.id, settings: settings)
        XCTAssertEqual(s2.transcriptionCalls, 1)
        XCTAssertEqual(b.record.status, .completed)
        XCTAssertEqual(b.transcript?.chunkReports.count, 2)
    }

    func test_I06_costEstimate() async throws {
        let (p, store, _) = env()
        let rec = try await makeTestMeeting(store: store, duration: 3600)
        XCTAssertEqual(p.estimateCost(record: rec, settings: settings).cost, 60 * 0.0036, accuracy: 1e-9)
        let five = [0, 870, 1740, 2610, 3480].enumerated().map { ChunkPlan(index: $0.offset, startSeconds: Double($0.element), endSeconds: min(Double($0.element) + 900, 3600), isWholeFile: false) }
        XCTAssertEqual(CostEstimator.estimate(durationSeconds: 3600, plans: five, usdPerMinute: 0.0036), 3720.0 / 60 * 0.0036, accuracy: 1e-9)
        XCTAssertTrue(CostEstimator.disclaimer.contains("估算")); XCTAssertTrue(CostEstimator.disclaimer.contains("非實際帳單"))
    }

    func test_I07_noRealNetwork() async throws {
        NetworkGuardProtocol.interceptedCount = 0
        URLProtocol.registerClass(NetworkGuardProtocol.self)
        defer { URLProtocol.unregisterClass(NetworkGuardProtocol.self) }
        let (p, store, server) = env()
        server.enqueueTranscription(Self.meetingResponse(0, 120))
        server.enqueueSummary(json: summaryJSON)
        let rec = try await makeTestMeeting(store: store, duration: 120)
        _ = try await p.process(meetingID: rec.id, settings: settings)
        XCTAssertEqual(NetworkGuardProtocol.interceptedCount, 0)
        XCTAssertGreaterThan(server.transport.callCount, 0)
    }

    func test_C20_chunkingDisabledSingleCall() async throws {
        let (p, store, server) = env(segmentation: PassthroughSegmentationStrategy(), alignment: SingleChunkAlignmentEngine())
        server.enqueueTranscription(Self.meetingResponse(0, 3600))
        server.enqueueSummary(json: summaryJSON)
        let rec = try await makeTestMeeting(store: store, duration: 3600)
        var s = settings; s.chunking.enableChunking = false
        let b = try await p.process(meetingID: rec.id, settings: s)
        XCTAssertEqual(server.transcriptionCalls, 1)
        XCTAssertEqual(server.requests(matching: "/upload/v1beta/files")[0].header("X-Goog-Upload-Header-Content-Length"), "1024")
        let chunkDir = store.meetingDirectory(id: rec.id).appendingPathComponent("chunks")
        XCTAssertFalse(FileManager.default.fileExists(atPath: chunkDir.path))
        XCTAssertEqual(b.transcript?.chunkReports.count, 1)
        let manifest = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Package.swift"), encoding: .utf8)
        let line = manifest.components(separatedBy: "\n").first { $0.contains("name: \"PipelineIntegrationTests\"") }!
        XCTAssertFalse(line.contains("ChunkingAndStitching"))
    }

    func test_C21_injectedStrategiesUsed() async throws {
        let plans = [ChunkPlan(index: 0, startSeconds: 0, endSeconds: 60, isWholeFile: false), ChunkPlan(index: 1, startSeconds: 50, endSeconds: 120, isWholeFile: false)]
        let alignment = RecordingAlignment()
        let (p, store, server) = env(segmentation: FixedPlanSegmentation(plans: plans), alignment: alignment)
        server.enqueueTranscription(Self.meetingResponse(0, 60)); server.enqueueTranscription(Self.meetingResponse(50, 120))
        server.enqueueSummary(json: summaryJSON)
        let rec = try await makeTestMeeting(store: store, duration: 120)
        let b = try await p.process(meetingID: rec.id, settings: settings)
        XCTAssertEqual(server.transcriptionCalls, 2)
        XCTAssertEqual(alignment.calls, 1)
        XCTAssertEqual(b.transcript?.speakers.map(\.id), ["G7"])
        XCTAssertEqual(b.transcript?.displayName(forSpeaker: "G7"), "替身講者")
    }
}
