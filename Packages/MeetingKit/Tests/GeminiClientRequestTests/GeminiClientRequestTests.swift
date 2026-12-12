import XCTest
import MeetingCore
@testable import GeminiClient
import MeetingKitTestSupport

final class GeminiClientRequestTests: XCTestCase {
    let key = SecretString("AI" + "zaSyTESTKEY_0123456789abcdefghijklmnopq")
    let builder = GeminiRequestBuilder()
    var tmp: URL!

    override func setUp() { tmp = Fixtures.tempDirectory() }

    func audioFile(_ name: String = "chunk.m4a", bytes: Int = 2048) -> URL {
        let u = tmp.appendingPathComponent(name); try! Data(repeating: 7, count: bytes).write(to: u); return u
    }

    func client(_ server: GeminiMockServer, sleeper: any Sleeper = RecordingSleeper(), log: any LogSink = NullLogSink()) -> GeminiTranscribeClient {
        GeminiTranscribeClient(transport: server.transport, keyProvider: StaticKeyProvider(key), retryPolicy: .noJitter, sleeper: sleeper, log: log)
    }

    func bodyJSON(_ r: HTTPRequest) -> [String: Any] { try! JSONSerialization.jsonObject(with: r.body!) as! [String: Any] }
    func tc(_ r: HTTPRequest) -> [String: Any] { ((bodyJSON(r)["generation_config"] as! [String: Any])["transcription_config"] as! [String: Any]) }
    func normalized(_ o: Any) -> String { String(data: try! JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]), encoding: .utf8)! }

    func test_G01_standardRequestMatchesSpec() throws {
        let opts = TranscriptionOptions(customVocabulary: ["Formade", "Nokori", "Grok Bot"])
        let (req, _) = try builder.transcriptionRequest(options: opts, audio: .uri("<files-api-uri>"), mimeType: "audio/m4a", key: key)
        let expected = #"{"model":"gemini-transcribe-1","input":[{"type":"audio","mime_type":"audio/m4a","uri":"<files-api-uri>"}],"generation_config":{"transcription_config":{"mode":{"type":"verbatim","diarization_mode":"speaker","timestamp_granularities":["word"]},"custom_vocabulary":["Formade","Nokori","Grok Bot"]}},"store":false}"#
        XCTAssertEqual(normalized(bodyJSON(req)), normalized(try JSONSerialization.jsonObject(with: Data(expected.utf8))))
    }

    func test_G02_keyOnlyInHeader() throws {
        let (req, _) = try builder.transcriptionRequest(options: TranscriptionOptions(), audio: .uri("u"), mimeType: "audio/m4a", key: key)
        key.withUnsafeValue { v in
            XCTAssertEqual(req.header("x-goog-api-key"), v)
            XCTAssertFalse(req.url.absoluteString.contains("key="))
            XCTAssertFalse(String(data: req.body!, encoding: .utf8)!.contains(v))
        }
        XCTAssertEqual(req.header("Content-Type"), "application/json")
    }

    func test_G03_noLanguageCodesByDefault() throws {
        let (req, _) = try builder.transcriptionRequest(options: TranscriptionOptions(), audio: .uri("u"), mimeType: "audio/m4a", key: key)
        XCTAssertNil(tc(req)["language_codes"])
    }

    func test_G04_forbiddenLanguageCodeThrowsWithoutHTTP() async {
        let server = GeminiMockServer()
        let c = client(server)
        for codes in [["cmn-Hans-CN"], ["CMN-hans-cn"], [" cmn-Hans-CN "], ["zh-TW", "cmn-Hans-CN"]] {
            do {
                _ = try await c.transcribe(AudioChunkInput(fileURL: audioFile(), format: .m4a, chunkIndex: 0), options: TranscriptionOptions(languageCodes: codes))
                XCTFail("should throw")
            } catch { XCTAssertTrue(error is GeminiRequestError, "\(error)") }
        }
        XCTAssertEqual(server.transport.callCount, 0)
    }

    func test_G05_zhTWHint() throws {
        var s = AppSettings(); s.useZhTWHint = true
        let (req, _) = try builder.transcriptionRequest(options: TranscriptionOptions(languageCodes: s.effectiveLanguageCodes), audio: .uri("u"), mimeType: "audio/m4a", key: key)
        XCTAssertEqual(tc(req)["language_codes"] as? [String], ["zh-TW"])
    }

    func test_G06_vocabularyNormalizationAndPlacement() throws {
        func run(_ v: [String]) throws -> ([String]?, [RequestBuildNote]) {
            let (b, notes) = try builder.transcriptionBody(options: TranscriptionOptions(customVocabulary: v), audio: .uri("u"), mimeType: "audio/m4a")
            let t = (b["generation_config"] as! [String: Any])["transcription_config"] as! [String: Any]
            XCTAssertNotNil(t["mode"])
            return (t["custom_vocabulary"] as? [String], notes)
        }
        XCTAssertNil(try run([]).0)
        XCTAssertEqual(try run([" RAG ", "", "API", "RAG", "  "]).0, ["RAG", "API"])
        let k1000 = (0..<1000).map { "w\($0)" }
        XCTAssertEqual(try run(k1000).0?.count, 1000)
        let (v1001, n1001) = try run((0..<1001).map { "w\($0)" })
        XCTAssertEqual(v1001?.count, 1000); XCTAssertEqual(n1001, [.vocabularyTruncated(dropped: 1)])
        let (v2500, n2500) = try run((0..<2500).map { "w\($0)" })
        XCTAssertEqual(v2500?.count, 1000); XCTAssertEqual(n2500, [.vocabularyTruncated(dropped: 1500)])
    }

    func test_G07_modelIDFromSettings() throws {
        let (req, _) = try builder.transcriptionRequest(options: TranscriptionOptions(modelID: "my-test-model"), audio: .uri("u"), mimeType: "audio/m4a", key: key)
        XCTAssertEqual(bodyJSON(req)["model"] as? String, "my-test-model")
        // production 原始碼中 "gemini-transcribe-1" 只出現在預設常數
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        var hits: [String] = []
        for case let f as URL in FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)! where f.pathExtension == "swift" {
            for line in try String(contentsOf: f, encoding: .utf8).components(separatedBy: "\n") where line.contains("\"gemini-transcribe-1\"") { hits.append(line) }
        }
        XCTAssertEqual(hits.count, 1, hits.joined(separator: "\n"))
        XCTAssertTrue(hits[0].contains("defaultSTTModelID"))
    }

    func test_G08_mimeTypes() async throws {
        XCTAssertEqual(UploadMIMEDecision.format(forContainer: "m4a").mimeType, "audio/m4a")
        XCTAssertEqual(UploadMIMEDecision.format(forContainer: "wav").mimeType, "audio/wav")
        XCTAssertEqual(UploadMIMEDecision.format(forContainer: "aac").mimeType, "audio/aac")
        XCTAssertEqual(UploadMIMEDecision.format(forContainer: "caf"), .transcodedToM4A(original: "caf"))
        XCTAssertEqual(UploadMIMEDecision.format(forContainer: "mp3"), .transcodedToM4A(original: "mp3"))
        for f in ["m4a", "wav", "aac", "caf", "mp3"] {
            let mime = UploadMIMEDecision.format(forContainer: f).mimeType
            XCTAssertFalse(["application/octet-stream", "audio/mp4", "audio/x-m4a", "audio/x-caf"].contains(mime))
        }
        let server = GeminiMockServer()
        server.enqueueTranscription(Fixtures.data("FX-1_multispeaker.json"))
        _ = try await client(server).transcribe(AudioChunkInput(fileURL: audioFile("a.wav"), format: .wav, chunkIndex: 0), options: TranscriptionOptions())
        let start = server.requests(matching: "/upload/v1beta/files")[0]
        let inter = server.requests(matching: "/v1beta/interactions")[0]
        let input = (bodyJSON(inter)["input"] as! [[String: Any]])[0]
        XCTAssertEqual(start.header("X-Goog-Upload-Header-Content-Type"), "audio/wav")
        XCTAssertEqual(input["mime_type"] as? String, "audio/wav")
    }

    func test_G09_filesAPIFlow() async throws {
        let server = GeminiMockServer()
        server.enqueueTranscription(Fixtures.data("FX-1_multispeaker.json"))
        _ = try await client(server).transcribe(AudioChunkInput(fileURL: audioFile(bytes: 4096), format: .m4a, chunkIndex: 0), options: TranscriptionOptions())
        let r = server.requests
        XCTAssertEqual(r.count, 4)
        XCTAssertEqual(r[0].url.path, "/upload/v1beta/files"); XCTAssertEqual(r[0].method, "POST")
        XCTAssertEqual(r[0].header("X-Goog-Upload-Protocol"), "resumable")
        XCTAssertEqual(r[0].header("X-Goog-Upload-Command"), "start")
        XCTAssertEqual(r[0].header("X-Goog-Upload-Header-Content-Length"), "4096")
        XCTAssertEqual(r[0].header("X-Goog-Upload-Header-Content-Type"), "audio/m4a")
        let display = ((try JSONSerialization.jsonObject(with: r[0].body!) as! [String: Any])["file"] as! [String: Any])["display_name"] as! String
        XCTAssertEqual(display, "chunk-000")
        XCTAssertEqual(r[1].url.path, "/upload-session/1")
        XCTAssertEqual(r[1].header("X-Goog-Upload-Offset"), "0")
        XCTAssertEqual(r[1].header("X-Goog-Upload-Command"), "upload, finalize")
        XCTAssertEqual(r[2].url.path, "/v1beta/interactions")
        XCTAssertEqual((bodyJSON(r[2])["input"] as! [[String: Any]])[0]["uri"] as? String, "https://generativelanguage.googleapis.com/v1beta/files/f1")
        XCTAssertEqual(r[3].method, "DELETE"); XCTAssertEqual(r[3].url.path, "/v1beta/files/f1")
    }

    func test_G10_inlineOnlyForSmallFiles() async throws {
        let server = GeminiMockServer()
        server.enqueueTranscription(Fixtures.data("FX-1_multispeaker.json"))
        server.enqueueTranscription(Fixtures.data("FX-1_multispeaker.json"))
        let c = client(server)
        _ = try await c.transcribe(AudioChunkInput(fileURL: audioFile("s.m4a", bytes: 1000), format: .m4a, chunkIndex: 0), options: TranscriptionOptions(allowInline: true))
        XCTAssertEqual(server.requests.count, 1)
        XCTAssertNotNil((bodyJSON(server.requests[0])["input"] as! [[String: Any]])[0]["data"])
        _ = try await c.transcribe(AudioChunkInput(fileURL: audioFile("b.m4a", bytes: 5 * 1024 * 1024 + 1), format: .m4a, chunkIndex: 0), options: TranscriptionOptions(allowInline: true))
        XCTAssertEqual(server.requests(matching: "/upload/v1beta/files").count, 1)
    }

    func test_G11_modeFields() throws {
        let (req, _) = try builder.transcriptionRequest(options: TranscriptionOptions(diarization: true, wordTimestamps: true), audio: .uri("u"), mimeType: "audio/m4a", key: key)
        let mode = tc(req)["mode"] as! [String: Any]
        XCTAssertEqual(mode["diarization_mode"] as? String, "speaker")
        XCTAssertEqual(mode["timestamp_granularities"] as? [String], ["word"])
        let s = String(data: req.body!, encoding: .utf8)!
        XCTAssertFalse(s.contains("smart")); XCTAssertFalse(s.contains("background"))
    }

    func test_G12_storeAlwaysFalse() throws {
        let (req, _) = try builder.transcriptionRequest(options: TranscriptionOptions(store: true), audio: .uri("u"), mimeType: "audio/m4a", key: key)
        XCTAssertEqual(bodyJSON(req)["store"] as? Bool, false)
    }

    func transcribeExpectingError(_ server: GeminiMockServer, sleeper: any Sleeper = RecordingSleeper()) async -> Error? {
        do { _ = try await client(server, sleeper: sleeper).transcribe(AudioChunkInput(fileURL: audioFile(), format: .m4a, chunkIndex: 0), options: TranscriptionOptions()); return nil }
        catch { return error }
    }

    func test_G13_badRequestNoRetry() async {
        let server = GeminiMockServer()
        server.enqueueTranscription(Fixtures.data("FX-6_error400.json"), status: 400)
        let e = await transcribeExpectingError(server) as? GeminiAPIError
        XCTAssertEqual(e?.category, .badRequest)
        XCTAssertTrue(e?.serverMessage.contains("Unsupported MIME type") ?? false)
        XCTAssertEqual(server.transcriptionCalls, 1)
    }

    func test_G14_authenticationNoRetry() async {
        for status in [401, 403] {
            let server = GeminiMockServer()
            server.enqueueTranscription(Data(#"{"error":{"code":401,"message":"API key not valid"}}"#.utf8), status: status) // 合成，非實測
            let e = await transcribeExpectingError(server) as? GeminiAPIError
            XCTAssertEqual(e?.category, .authentication)
            XCTAssertEqual(e?.userMessage(), "API Key 無效或沒有權限")
            XCTAssertEqual(server.transcriptionCalls, 1)
        }
    }

    func test_G15_rateLimitBackoff() async throws {
        let s1 = GeminiMockServer(), sl1 = RecordingSleeper()
        s1.enqueueTranscription(step: .response(HTTPResponse(statusCode: 429, headers: ["Retry-After": "2"])))
        s1.enqueueTranscription(Fixtures.data("FX-1_multispeaker.json"))
        _ = try await client(s1, sleeper: sl1).transcribe(AudioChunkInput(fileURL: audioFile(), format: .m4a, chunkIndex: 0), options: TranscriptionOptions())
        XCTAssertEqual(sl1.log.all, [2])

        let s2 = GeminiMockServer(), sl2 = RecordingSleeper()
        for _ in 0..<4 { s2.enqueueTranscription(step: .response(HTTPResponse(statusCode: 429))) }
        let e = await transcribeExpectingError(s2, sleeper: sl2) as? GeminiAPIError
        XCTAssertEqual(e?.category, .rateLimited)
        XCTAssertEqual(sl2.log.all, [5, 15, 45])
        XCTAssertEqual(s2.transcriptionCalls, 4)
    }

    func test_G16_serverErrorBackoffThenSuccess() async throws {
        for status in [500, 503] {
            let s = GeminiMockServer(), sl = RecordingSleeper()
            s.enqueueTranscription(step: .response(HTTPResponse(statusCode: status)))
            s.enqueueTranscription(step: .response(HTTPResponse(statusCode: status)))
            s.enqueueTranscription(Fixtures.data("FX-1_multispeaker.json"))
            let c = GeminiTranscribeClient(transport: s.transport, keyProvider: StaticKeyProvider(key), retryPolicy: RetryPolicy(jitter: { 1 }), sleeper: sl)
            _ = try await c.transcribe(AudioChunkInput(fileURL: audioFile(), format: .m4a, chunkIndex: 0), options: TranscriptionOptions())
            XCTAssertEqual(s.transcriptionCalls, 3)
            XCTAssertEqual(sl.log.all.count, 2)
            XCTAssertEqual(sl.log.all[0], 1.2, accuracy: 1e-9); XCTAssertEqual(sl.log.all[1], 2.4, accuracy: 1e-9)
            XCTAssertTrue((0.8...1.2).contains(RetryPolicy().delay(for: GeminiAPIError(category: .server), attempt: 0)))
        }
    }

    func test_G17_networkErrorsRetryCancellationPropagates() async throws {
        struct SSLEOFError: Error, CustomStringConvertible { var description: String { "SSLEOFError: EOF occurred in violation of protocol" } }
        for err in [URLError(.timedOut) as Error, URLError(.notConnectedToInternet), SSLEOFError()] {
            let s = GeminiMockServer(), sl = RecordingSleeper()
            s.enqueueTranscription(step: .error(err))
            s.enqueueTranscription(Fixtures.data("FX-1_multispeaker.json"))
            _ = try await client(s, sleeper: sl).transcribe(AudioChunkInput(fileURL: audioFile(), format: .m4a, chunkIndex: 0), options: TranscriptionOptions())
            XCTAssertEqual(s.transcriptionCalls, 2)
        }
        let s = GeminiMockServer()
        s.enqueueTranscription(step: .error(CancellationError()))
        let e = await transcribeExpectingError(s)
        XCTAssertTrue(e is CancellationError)
        XCTAssertEqual(s.transcriptionCalls, 1)
    }

    func test_G18_decodingAndPayloadTooLarge() async {
        let s1 = GeminiMockServer()
        s1.enqueueTranscription(Data("<html>oops</html>".utf8))
        let e1 = await transcribeExpectingError(s1) as? GeminiAPIError
        XCTAssertEqual(e1?.category, .decoding)
        XCTAssertEqual(e1?.rawBody, Data("<html>oops</html>".utf8))
        let s2 = GeminiMockServer()
        s2.enqueueTranscription(Data(), status: 413)
        let e2 = await transcribeExpectingError(s2) as? GeminiAPIError
        XCTAssertEqual(e2?.category, .payloadTooLarge)
    }

    func test_G19_errorBodyShapes() {
        XCTAssertEqual(GeminiErrorClassifier.errorMessage(status: 400, body: Fixtures.data("FX-6_error400.json")), "Unsupported MIME type: application/octet-stream")
        XCTAssertEqual(GeminiErrorClassifier.errorMessage(status: 400, body: Data(#"{"error":{"code":400,"message":"bad"}}"#.utf8)), "bad")
        let fallback = HTTPURLResponse.localizedString(forStatusCode: 500)
        XCTAssertEqual(GeminiErrorClassifier.errorMessage(status: 500, body: Data(#"{"error":{"code":500}}"#.utf8)), fallback)
        XCTAssertEqual(GeminiErrorClassifier.errorMessage(status: 500, body: Data("not json".utf8)), fallback)
        XCTAssertEqual(GeminiErrorClassifier.errorMessage(status: 500, body: Data()), fallback)
    }

    func test_G20_redactor() {
        let fake = "AIzaSy" + String(repeating: "x", count: 33)
        let r = Redactor(knownSecrets: [SecretString("my-stored-secret-value")])
        let out = r.redact("error with \(fake) and my-stored-secret-value")
        XCTAssertFalse(out.contains(fake)); XCTAssertFalse(out.contains("my-stored-secret-value"))
        XCTAssertTrue(out.contains("***"))
    }

    func test_G21_testConnection() async {
        func run(_ step: MockHTTPTransport.Step) async -> (ConnectionTestResult, MockHTTPTransport) {
            let t = MockHTTPTransport(steps: [step])
            let c = GeminiTranscribeClient(transport: t, keyProvider: StaticKeyProvider(key), retryPolicy: .noJitter, sleeper: RecordingSleeper())
            return (await c.testConnection(modelID: "gemini-transcribe-1"), t)
        }
        let (ok, t1) = await run(.response(HTTPResponse(statusCode: 200, body: Data("{}".utf8))))
        XCTAssertEqual(ok, .ok)
        XCTAssertEqual(t1.requests[0].method, "GET")
        XCTAssertEqual(t1.requests[0].url.path, "/v1beta/models")
        XCTAssertEqual(t1.requests[0].url.query, "pageSize=1")
        XCTAssertNil(t1.requests[0].body)
        XCTAssertNotNil(t1.requests[0].header("x-goog-api-key"))
        XCTAssertFalse(t1.requests.contains { $0.url.path.contains("interactions") })
        if case .invalidKey = await run(.response(HTTPResponse(statusCode: 403))).0 {} else { XCTFail("403") }
        if case .network = await run(.error(URLError(.notConnectedToInternet))).0 {} else { XCTFail("network") }
        let r500 = await run(.response(HTTPResponse(statusCode: 500))).0
        XCTAssertEqual(r500, .unknown(500))
    }

    func test_G22_costFromUsage() {
        XCTAssertEqual(CostEstimator.fromUsage(inputTokens: 4502, outputTokens: 688), 0.010788, accuracy: 1e-6)
        XCTAssertEqual(CostEstimator.fromUsage(inputTokens: 2626, outputTokens: 373), 0.00608, accuracy: 1e-6)
    }

    func test_G23_sequentialChunksByDefault() {
        // 並行度預設 1、上限 3（實際序列送出由 I-02 驗證呼叫順序）
        XCTAssertEqual(AppSettings().maxConcurrentChunks, 1)
        var s = AppSettings(); s.maxConcurrentChunks = 9
        XCTAssertEqual(s.validated().0.maxConcurrentChunks, 3)
    }

    func test_G24_pollUntilActive() async throws {
        let t = MockHTTPTransport()
        let sl = RecordingSleeper()
        t.handler = { req in
            if req.url.path == "/upload/v1beta/files" { return .response(HTTPResponse(statusCode: 200, headers: ["x-goog-upload-url": "https://generativelanguage.googleapis.com/upload-session/1"])) }
            if req.url.path.contains("upload-session") { return .response(HTTPResponse(statusCode: 200, body: Data(#"{"file":{"name":"files/p","uri":"https://x/files/p","state":"PROCESSING"}}"#.utf8))) }
            return nil
        }
        t.enqueue(status: 200, json: #"{"name":"files/p","uri":"https://x/files/p","state":"PROCESSING"}"#)
        t.enqueue(status: 200, json: #"{"name":"files/p","uri":"https://x/files/p","state":"ACTIVE"}"#)
        t.enqueue(.response(HTTPResponse(statusCode: 200, body: Fixtures.data("FX-1_multispeaker.json"))))
        t.enqueue(status: 200, json: "{}")
        let c = GeminiTranscribeClient(transport: t, keyProvider: StaticKeyProvider(key), retryPolicy: .noJitter, sleeper: sl)
        _ = try await c.transcribe(AudioChunkInput(fileURL: audioFile(), format: .m4a, chunkIndex: 0), options: TranscriptionOptions())
        let paths = t.requests.map { "\($0.method) \($0.url.path)" }
        XCTAssertEqual(paths, ["POST /upload/v1beta/files", "POST /upload-session/1", "GET /v1beta/files/p", "GET /v1beta/files/p", "POST /v1beta/interactions", "DELETE /v1beta/files/p"])
        XCTAssertEqual(sl.log.all, [1, 1])

        // 超時（30 s）→ 失敗
        let t2 = MockHTTPTransport(handler: { req in
            if req.url.path == "/upload/v1beta/files" { return .response(HTTPResponse(statusCode: 200, headers: ["x-goog-upload-url": "https://generativelanguage.googleapis.com/upload-session/1"])) }
            if req.method == "DELETE" { return .response(HTTPResponse(statusCode: 200)) }
            return .response(HTTPResponse(statusCode: 200, body: Data(#"{"file":{"name":"files/p","uri":"https://x/files/p","state":"PROCESSING"}}"#.utf8)))
        })
        let sl2 = RecordingSleeper()
        let c2 = GeminiTranscribeClient(transport: t2, keyProvider: StaticKeyProvider(key), retryPolicy: .noJitter, sleeper: sl2)
        do { _ = try await c2.transcribe(AudioChunkInput(fileURL: audioFile(), format: .m4a, chunkIndex: 0), options: TranscriptionOptions()); XCTFail() } catch {}
        XCTAssertEqual(sl2.log.all.count, 30)
        XCTAssertFalse(t2.requests.contains { $0.url.path.contains("interactions") })
    }

    func test_G25_timeouts() throws {
        let def = TranscriptionOptions()
        XCTAssertEqual(def.uploadTimeoutSeconds, 120); XCTAssertEqual(def.transcribeTimeoutSeconds, 180)
        let (req, _) = try builder.transcriptionRequest(options: TranscriptionOptions(transcribeTimeoutSeconds: 300), audio: .uri("u"), mimeType: "audio/m4a", key: key)
        XCTAssertEqual(req.timeout, 300)
        XCTAssertEqual(builder.uploadStartRequest(byteCount: 1, mimeType: "audio/m4a", displayName: "chunk-000", key: key, timeout: 99).timeout, 99)
        var s = AppSettings(); s.uploadTimeoutSeconds = 45; s.transcribeTimeoutSeconds = 240
        let o = TranscriptionOptions(uploadTimeoutSeconds: Double(s.uploadTimeoutSeconds), transcribeTimeoutSeconds: Double(s.transcribeTimeoutSeconds))
        XCTAssertEqual(o.uploadTimeoutSeconds, 45); XCTAssertEqual(o.transcribeTimeoutSeconds, 240)
    }
}
