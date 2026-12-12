import XCTest
import MeetingCore
@testable import Persistence
import Orchestration
import TranscriptParsing
import ChineseConversion
import Summarization
import MeetingKitTestSupport

final class PersistenceAndExportTests: XCTestCase {
    func sampleBundle(id: UUID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!) -> MeetingBundle {
        let audio = AudioAsset(id: UUID(uuidString: "AAAAAAAA-2222-3333-4444-555555555555")!, relativePath: "audio/original.m4a", originalFilename: "週會.m4a",
                               container: "m4a", durationSeconds: 75, byteCount: 1000, sampleRate: 44100, channels: 1, source: .recorded)
        let record = MeetingRecord(id: id, title: "產品週會", createdAt: Date(timeIntervalSince1970: 1_797_000_000), audio: audio, status: .completed)
        let speakers = [SpeakerProfile(id: "G0", displayName: "王經理"), SpeakerProfile(id: "G1", colorIndex: 1)]
        let segments = [TranscriptSegment(id: UUID(uuidString: "BBBBBBBB-2222-3333-4444-555555555555")!, speakerID: "G0", startSeconds: 0, endSeconds: 5, rawText: "我们开始吧", text: "我們開始吧"),
                        TranscriptSegment(id: UUID(uuidString: "CCCCCCCC-2222-3333-4444-555555555555")!, speakerID: "G1", startSeconds: 65.4, endSeconds: 70, rawText: "好的", text: "好的")]
        let t = TranscriptDocument(durationSeconds: 75, words: [WordTiming(text: "我", startSeconds: 0, endSeconds: 0.2, localSpeaker: "spk:0", globalSpeakerID: "G0")],
                                   speakers: speakers, segments: segments, chunkReports: [], warnings: [], conversion: "opencc-s2twp", sttModelID: "gemini-transcribe-1",
                                   generatedAt: Date(timeIntervalSince1970: 1_797_000_100))
        let s = MeetingSummary(title: "產品週會", overview: "討論上線時程。", keyPoints: ["時程", "預算"], decisions: ["下週上線"],
                               actionItems: [ActionItem(task: "準備發布說明", owner: "王經理", due: "週五"), ActionItem(task: "確認預算")],
                               openQuestions: [], modelID: "gemini-3.5-flash-lite", templateID: "default", generatedAt: Date(timeIntervalSince1970: 1_797_000_200))
        return MeetingBundle(record: record, transcript: t, summary: s)
    }

    func test_L01_saveLoadRoundTrip() async throws {
        let store = FileMeetingStore(root: Fixtures.tempDirectory())
        let b = sampleBundle()
        try await store.save(b)
        let loaded = try await store.load(id: b.record.id)
        XCTAssertEqual(loaded, b)
        let ids = try await store.list().map(\.id)
        XCTAssertEqual(ids, [b.record.id])
    }

    func test_L02_atomicWriteFailureKeepsOriginal() async throws {
        let root = Fixtures.tempDirectory()
        let b = sampleBundle()
        try await FileMeetingStore(root: root).save(b)
        struct Boom: Error {}
        let failing = FileMeetingStore(root: root, writer: { data, url in
            try data.prefix(10).write(to: url.appendingPathExtension("tmp"))
            throw Boom()
        })
        var changed = b; changed.record.title = "改過"
        do { try await failing.save(changed); XCTFail() } catch {}
        let title = try await FileMeetingStore(root: root).load(id: b.record.id).record.title
        XCTAssertEqual(title, "產品週會")
    }

    func test_L03_newerSchemaReadOnly() async throws {
        let root = Fixtures.tempDirectory()
        let store = FileMeetingStore(root: root)
        var b = sampleBundle()
        b.record.schemaVersion = 2
        try await store.save(b)
        let meetingFile = store.meetingDirectory(id: b.record.id).appendingPathComponent("meeting.json")
        let before = try Data(contentsOf: meetingFile)
        let loaded = try await store.load(id: b.record.id)
        XCTAssertTrue(loaded.isReadOnly)
        do { try await store.saveRecord(loaded.record); XCTFail() } catch { XCTAssertEqual(error as? MeetingStoreError, .readOnly) }
        XCTAssertEqual(try Data(contentsOf: meetingFile), before)
    }

    func test_L04_deleteRemovesEverything() async throws {
        let store = FileMeetingStore(root: Fixtures.tempDirectory())
        let rec = try await makeTestMeeting(store: store, duration: 10)
        try await store.saveRawResponse(Data("{}".utf8), meetingID: rec.id, chunkIndex: 0)
        let dir = store.meetingDirectory(id: rec.id)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("chunks"), withIntermediateDirectories: true)
        try await store.delete(id: rec.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }

    func test_L04_trashAndRestoreForUndo() async throws {
        let store = FileMeetingStore(root: Fixtures.tempDirectory())
        let rec = try await makeTestMeeting(store: store, duration: 10)
        try store.moveToTrash(id: rec.id)
        let afterTrash = try await store.list().map(\.id)
        XCTAssertEqual(afterTrash, [])
        try store.restoreFromTrash(id: rec.id)
        let restored = try await store.load(id: rec.id).record
        XCTAssertEqual(restored, rec)
        try store.moveToTrash(id: rec.id)
        store.emptyTrash()
        XCTAssertThrowsError(try store.restoreFromTrash(id: rec.id))
    }

    func test_L05_markdownGolden() async throws {
        let md = MarkdownExporter.render(bundle: sampleBundle())
        XCTAssertEqual(md, Fixtures.string("export_golden.md"))
    }

    func test_L06_exportSafety() async throws {
        let store = FileMeetingStore(root: Fixtures.tempDirectory())
        let b = sampleBundle()
        try await store.save(b)
        try await store.saveRawResponse(Fixtures.data("FX-1_multispeaker.json"), meetingID: b.record.id, chunkIndex: 0)
        let md = try await store.exportMarkdown(id: b.record.id, options: MarkdownExportOptions())
        XCTAssertFalse(md.contains("AIza")); XCTAssertFalse(md.contains("annotations")); XCTAssertFalse(md.contains("start_index"))
        XCTAssertEqual(MarkdownExporter.safeFilename("Q1/Q2: 計畫\\回顧"), "Q1_Q2_ 計畫_回顧.md")
    }

    func pipeline(_ store: FileMeetingStore, server: GeminiMockServer) -> MeetingPipeline {
        let key = StaticKeyProvider(SecretString("k"))
        let orch = TranscriptionOrchestrator(segmentation: PassthroughSegmentationStrategy(), alignment: SingleChunkAlignmentEngine(), transcription: StubTranscription(),
                                             parser: TranscriptParser(), converter: PassthroughConverter(), store: store)
        return MeetingPipeline(store: store, orchestrator: orch, summarizer: MeetingSummaryClient(transport: GeminiAuthenticatedTransportShim(server: server)), keyProvider: key)
    }

    func test_L07_resummarizeOnlyWritesSummary() async throws {
        let store = FileMeetingStore(root: Fixtures.tempDirectory())
        let b = sampleBundle()
        try await store.save(b)
        let tURL = store.meetingDirectory(id: b.record.id).appendingPathComponent("transcript.json")
        let before = try Data(contentsOf: tURL)
        let mtime = try FileManager.default.attributesOfItem(atPath: tURL.path)[.modificationDate] as! Date
        let server = GeminiMockServer()
        server.enqueueSummary(json: #"{"title":"新摘要","overview":"o","keyPoints":[],"decisions":[],"actionItems":[],"openQuestions":[]}"#)
        var s = AppSettings(); s.hasAcknowledgedPrivacyNotice = true; s.enableOpenCCS2TWP = false
        _ = try await pipeline(store, server: server).resummarize(meetingID: b.record.id, settings: s)
        XCTAssertEqual(try Data(contentsOf: tURL), before)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: tURL.path)[.modificationDate] as? Date, mtime)
        let st = try await store.load(id: b.record.id).summary?.title
        XCTAssertEqual(st, "新摘要")
    }

    func test_L08_rawResponsePerChunk() async throws {
        let store = FileMeetingStore(root: Fixtures.tempDirectory())
        let rec = try await makeTestMeeting(store: store, duration: 10)
        for i in 0..<3 { try await store.saveRawResponse(Data("{\"i\":\(i)}".utf8), meetingID: rec.id, chunkIndex: i) }
        let raws = try await store.loadRawResponses(meetingID: rec.id)
        XCTAssertEqual(raws.keys.sorted(), [0, 1, 2])
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.meetingDirectory(id: rec.id).appendingPathComponent("raw/chunk-000.response.json").path))
    }

    func test_L09_chunkFilesDeletedByDefault() async throws {
        for keep in [false, true] {
            let store = FileMeetingStore(root: Fixtures.tempDirectory())
            let rec = try await makeTestMeeting(store: store, duration: 120)
            let orch = TranscriptionOrchestrator(segmentation: TwoChunkSegmentation(), alignment: SingleChunkAlignmentEngine(), transcription: StubTranscription(),
                                                 parser: TranscriptParser(), converter: PassthroughConverter(), store: store)
            let job = MeetingJob(meetingID: rec.id, audio: rec.audio, audioFileURL: store.meetingDirectory(id: rec.id).appendingPathComponent(rec.audio.relativePath),
                                 chunkDirectory: store.meetingDirectory(id: rec.id).appendingPathComponent("chunks"), options: TranscriptionOptions(), keepChunkFiles: keep)
            _ = try await orch.run(job, progress: { _ in })
            let files = (try? FileManager.default.contentsOfDirectory(atPath: job.chunkDirectory.path)) ?? []
            XCTAssertEqual(files.count, keep ? 2 : 0)
            XCTAssertTrue(FileManager.default.fileExists(atPath: job.audioFileURL.path))
        }
    }
}

struct StubTranscription: TranscriptionService {
    func transcribe(_ input: AudioChunkInput, options: TranscriptionOptions) async throws -> RawTranscriptionResponse {
        RawTranscriptionResponse(httpStatus: 200, body: Fixtures.data("FX-1_multispeaker.json"), elapsed: 0, usage: nil)
    }
    func testConnection(modelID: String) async -> ConnectionTestResult { .ok }
}

struct TwoChunkSegmentation: AudioSegmentationStrategy {
    func plan(totalDurationSeconds: Double, config: ChunkingConfig) -> [ChunkPlan] {
        [ChunkPlan(index: 0, startSeconds: 0, endSeconds: totalDurationSeconds / 2 + 10, isWholeFile: false),
         ChunkPlan(index: 1, startSeconds: totalDurationSeconds / 2 - 10, endSeconds: totalDurationSeconds, isWholeFile: false)]
    }
    func export(_ plan: ChunkPlan, from source: AudioAsset, sourceURL: URL, to directory: URL) async throws -> AudioChunkFile {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let u = directory.appendingPathComponent(String(format: "chunk-%03d.m4a", plan.index))
        try Data(repeating: 1, count: 10).write(to: u)
        return AudioChunkFile(plan: plan, fileURL: u, uploadFormat: .m4a)
    }
}

struct GeminiAuthenticatedTransportShim: GeminiAuthorizedTransport {
    let server: GeminiMockServer
    func send(_ request: HTTPRequest) async throws -> HTTPResponse { try await server.transport.send(request) }
}
