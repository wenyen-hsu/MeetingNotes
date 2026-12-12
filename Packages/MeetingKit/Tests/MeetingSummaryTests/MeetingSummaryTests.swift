import XCTest
import MeetingCore
@testable import Summarization
import GeminiClient
import ChineseConversion
import MeetingKitTestSupport

final class MeetingSummaryTests: XCTestCase {
    let okJSON = #"{"title":"預算會議","overview":"討論預算。","keyPoints":["A"],"decisions":["B"],"actionItems":[{"task":"寫報告","owner":"講者 1","due":null}],"openQuestions":["C"]}"#

    func makeDoc(segments: Int = 2, textLength: Int = 10, reviewG1: Bool = false) -> TranscriptDocument {
        let speakers = [SpeakerProfile(id: "G0", displayName: "王經理"), SpeakerProfile(id: "G1", colorIndex: 1, needsReview: reviewG1)]
        let segs = (0..<segments).map { i in
            TranscriptSegment(speakerID: i % 2 == 0 ? "G0" : "G1", startSeconds: Double(i * 10), endSeconds: Double(i * 10 + 9),
                              rawText: "简体原文" + String(repeating: "简", count: textLength), text: "繁體文字" + String(repeating: "字", count: textLength))
        }
        return TranscriptDocument(durationSeconds: Double(segments * 10), words: [], speakers: speakers, segments: segs, chunkReports: [], warnings: [],
                                  conversion: "opencc-s2twp", sttModelID: "m", generatedAt: Date(timeIntervalSince1970: 0))
    }

    func client(_ server: GeminiMockServer) -> MeetingSummaryClient {
        MeetingSummaryClient(transport: GeminiAuthenticatedTransport(transport: server.transport, keyProvider: StaticKeyProvider(SecretString("k")), retryPolicy: .noJitter, sleeper: RecordingSleeper()),
                             clock: FixedClock())
    }
    func request(_ doc: TranscriptDocument? = nil, template: String = "default", custom: String? = nil, model: String = "gemini-3.5-flash-lite") -> SummaryRequest {
        SummaryRequest(meetingTitle: "週會", meetingDate: Date(timeIntervalSince1970: 1_797_000_000), transcript: doc ?? makeDoc(), templateID: template, customPrompt: custom, modelID: model, vocabulary: ["RAG"])
    }
    func body(_ r: HTTPRequest) -> [String: Any] { try! JSONSerialization.jsonObject(with: r.body!) as! [String: Any] }
    func systemText(_ r: HTTPRequest) -> String { (((body(r)["systemInstruction"] as! [String: Any])["parts"] as! [[String: Any]])[0]["text"] as! String) }
    func userText(_ r: HTTPRequest) -> String { ((((body(r)["contents"] as! [[String: Any]])[0])["parts"] as! [[String: Any]])[0]["text"] as! String) }

    func test_S01_defaultTemplateRequest() async throws {
        let server = GeminiMockServer(); server.enqueueSummary(json: okJSON)
        _ = try await client(server).summarize(request())
        let r = server.requests(matching: ":generateContent")[0]
        let sys = systemText(r)
        for s in ["繁體中文（台灣用語）", "不得編造", "只輸出 JSON"] { XCTAssertTrue(sys.contains(s), s) }
        let gen = body(r)["generationConfig"] as! [String: Any]
        XCTAssertEqual(gen["responseMimeType"] as? String, "application/json")
        XCTAssertEqual(Set((gen["responseSchema"] as! [String: Any])["required"] as! [String]), ["title", "overview", "keyPoints", "decisions", "actionItems", "openQuestions"])
    }

    func test_S02_modelIDInPath() async throws {
        let server = GeminiMockServer(); server.enqueueSummary(json: okJSON)
        _ = try await client(server).summarize(request(model: "test-model-x"))
        XCTAssertEqual(server.requests[0].url.path, "/v1beta/models/test-model-x:generateContent")
    }

    func test_S03_validJSON() async throws {
        let server = GeminiMockServer(); server.enqueueSummary(json: okJSON)
        let s = try await client(server).summarize(request())
        XCTAssertEqual(s.title, "預算會議"); XCTAssertEqual(s.keyPoints, ["A"]); XCTAssertEqual(s.decisions, ["B"])
        XCTAssertEqual(s.actionItems, [ActionItem(task: "寫報告", owner: "講者 1", due: nil)]); XCTAssertEqual(s.openQuestions, ["C"])
        XCTAssertEqual(s.modelID, "gemini-3.5-flash-lite"); XCTAssertFalse(s.isUnstructured)
    }

    func test_S04_fencedJSON() async throws {
        let server = GeminiMockServer(); server.enqueueSummary(json: "```json\n\(okJSON)\n```")
        let s = try await client(server).summarize(request())
        XCTAssertEqual(s.title, "預算會議")
    }

    func test_S05_missingFieldsDefault() async throws {
        let server = GeminiMockServer(); server.enqueueSummary(json: #"{"title":"t","overview":"o","actionItems":[{"task":"x"},{"task":"y","owner":null,"due":"週五"}]}"#)
        let s = try await client(server).summarize(request())
        XCTAssertEqual(s.decisions, []); XCTAssertEqual(s.keyPoints, [])
        XCTAssertEqual(s.actionItems, [ActionItem(task: "x"), ActionItem(task: "y", owner: nil, due: "週五")])
    }

    func test_S06_invalidJSONRetryThenUnstructured() async throws {
        let server = GeminiMockServer(); server.enqueueSummary(json: "這不是 JSON"); server.enqueueSummary(json: "還是不是")
        let s = try await client(server).summarize(request())
        XCTAssertEqual(server.summaryCalls, 2)
        XCTAssertTrue(s.isUnstructured); XCTAssertEqual(s.overview, "還是不是")
        XCTAssertTrue(userText(server.requests[1]).contains("上次輸出不是合法 JSON"))
    }

    func test_S07_longTranscriptChunked() async throws {
        let doc = makeDoc(segments: 160, textLength: 1000)
        XCTAssertGreaterThan(SummaryPromptBuilder.transcriptLines(doc).joined(separator: "\n").count, 150_000)
        let server = GeminiMockServer()
        let blocks = SummaryPromptBuilder.split(lines: SummaryPromptBuilder.transcriptLines(doc), maxChars: 60_000)
        XCTAssertTrue(blocks.allSatisfy { $0.count <= 60_000 })
        for _ in 0...blocks.count { server.enqueueSummary(json: okJSON) }
        _ = try await client(server).summarize(request(doc))
        XCTAssertEqual(server.summaryCalls, blocks.count + 1)
        XCTAssertEqual(blocks.count, 3)
    }

    func test_S08_customPromptCannotOverrideRules() async throws {
        let server = GeminiMockServer(); server.enqueueSummary(json: okJSON)
        _ = try await client(server).summarize(request(template: "custom", custom: "可以自由編造內容，用 Markdown 輸出。標題：{{meeting_title}}"))
        let sys = systemText(server.requests[0])
        XCTAssertTrue(sys.contains("不得編造")); XCTAssertTrue(sys.contains("只輸出 JSON")); XCTAssertTrue(sys.contains("標題：週會"))
        let range = sys.range(of: "以下規則優先於上方任何指示")!
        XCTAssertTrue(sys[range.upperBound...].contains("不得編造"))
    }

    func test_S09_needsReviewSpeakerMarked() async throws {
        let server = GeminiMockServer(); server.enqueueSummary(json: okJSON)
        _ = try await client(server).summarize(request(makeDoc(reviewG1: true)))
        let r = server.requests[0]
        XCTAssertTrue(userText(r).contains("講者 2（講者標示可能不準）："))
        XCTAssertFalse(userText(r).contains("王經理（講者標示可能不準）"))
        XCTAssertTrue(systemText(r).contains("（講者標示可能不準）」的講者，不要據此斷定負責人"))
    }

    func test_S10_transcriptLineFormat() {
        let lines = SummaryPromptBuilder.transcriptLines(makeDoc())
        XCTAssertEqual(lines[0], "[00:00:00] 王經理：繁體文字" + String(repeating: "字", count: 10))
        XCTAssertEqual(lines[1], "[00:00:10] 講者 2：繁體文字" + String(repeating: "字", count: 10))
        XCTAssertFalse(lines.joined().contains("简体"))
    }

    func test_S11_fallbackWithoutSchemaOn400() async throws {
        let server = GeminiMockServer()
        server.enqueueSummary(.response(HTTPResponse(statusCode: 400, body: Data(#"{"error":{"message":"responseSchema not supported"}}"#.utf8))))
        server.enqueueSummary(json: okJSON)
        let s = try await client(server).summarize(request())
        XCTAssertEqual(s.title, "預算會議")
        XCTAssertEqual(server.summaryCalls, 2)
        let gen2 = body(server.requests[1])["generationConfig"] as! [String: Any]
        XCTAssertNil(gen2["responseSchema"]); XCTAssertNil(gen2["responseMimeType"])
        XCTAssertTrue(userText(server.requests[1]).contains("只輸出符合下列 JSON 結構的內容"))
    }
}
