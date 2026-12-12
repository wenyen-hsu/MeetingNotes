import Foundation
import MeetingCore

public struct GeminiFile: Equatable, Sendable {
    public var name: String
    public var uri: String
    public var mimeType: String?
    public var sizeBytes: String?
    public var state: String?

    static func parse(_ data: Data) -> GeminiFile? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let f = obj["file"] as? [String: Any] ?? obj
        guard let name = f["name"] as? String, let uri = f["uri"] as? String else { return nil }
        return GeminiFile(name: name, uri: uri, mimeType: f["mimeType"] as? String,
                          sizeBytes: (f["sizeBytes"] as? String) ?? (f["sizeBytes"] as? NSNumber)?.stringValue,
                          state: f["state"] as? String)
    }
}

/// Files API：resumable 上傳、輪詢 ACTIVE、刪除（6.4）
public struct GeminiFilesAPI: Sendable {
    let builder: GeminiRequestBuilder
    let sender: RetryingSender
    let sleeper: any Sleeper
    public var pollIntervalSeconds: Double = 1
    public var pollTimeoutSeconds: Double = 30

    init(builder: GeminiRequestBuilder, sender: RetryingSender, sleeper: any Sleeper) {
        self.builder = builder; self.sender = sender; self.sleeper = sleeper
    }

    func upload(data: Data, mimeType: String, displayName: String, key: SecretString, timeout: Double, chunkIndex: Int) async throws -> GeminiFile {
        let start = builder.uploadStartRequest(byteCount: data.count, mimeType: mimeType, displayName: displayName, key: key, timeout: timeout)
        let startResp = try await sender.send(start, chunkIndex: chunkIndex)
        guard let urlString = startResp.header("x-goog-upload-url"), let uploadURL = URL(string: urlString) else {
            throw GeminiAPIError(category: .decoding, httpStatus: startResp.statusCode, serverMessage: "缺少 x-goog-upload-url")
        }
        let finalize = builder.uploadFinalizeRequest(uploadURL: uploadURL, data: data, key: key, timeout: timeout)
        let resp = try await sender.send(finalize, chunkIndex: chunkIndex)
        guard var file = GeminiFile.parse(resp.body) else {
            throw GeminiAPIError(category: .decoding, httpStatus: resp.statusCode, serverMessage: "上傳回應無法解析", rawBody: resp.body)
        }
        if let state = file.state, state != "ACTIVE" {
            var waited = 0.0
            while file.state != "ACTIVE" {
                if file.state == "FAILED" || waited >= pollTimeoutSeconds {
                    await delete(name: file.name, key: key, chunkIndex: chunkIndex)
                    throw GeminiAPIError(category: .unknown, serverMessage: "上傳的檔案未進入 ACTIVE 狀態（\(file.state ?? "?")）")
                }
                try await sleeper.sleep(seconds: pollIntervalSeconds)
                waited += pollIntervalSeconds
                let r = try await sender.send(builder.fileRequest(name: file.name, method: "GET", key: key), chunkIndex: chunkIndex)
                if let f = GeminiFile.parse(r.body) { file = f }
            }
        }
        return file
    }

    /// 盡力刪除；失敗只記 log，不影響結果
    func delete(name: String, key: SecretString, chunkIndex: Int) async {
        _ = try? await sender.send(builder.fileRequest(name: name, method: "DELETE", key: key), chunkIndex: chunkIndex, retry: false)
    }
}

public struct GeminiTranscribeClient: TranscriptionService {
    let builder: GeminiRequestBuilder
    let keyProvider: any APIKeyProviding
    let sender: RetryingSender
    let files: GeminiFilesAPI
    let log: any LogSink

    public init(transport: any HTTPTransport, keyProvider: any APIKeyProviding, builder: GeminiRequestBuilder = GeminiRequestBuilder(),
                retryPolicy: RetryPolicy = RetryPolicy(), sleeper: any Sleeper = TaskSleeper(), log: any LogSink = NullLogSink()) {
        self.builder = builder; self.keyProvider = keyProvider; self.log = log
        sender = RetryingSender(transport: transport, policy: retryPolicy, sleeper: sleeper, log: log)
        files = GeminiFilesAPI(builder: builder, sender: sender, sleeper: sleeper)
    }

    func requireKey() throws -> SecretString {
        guard let k = try keyProvider.currentAPIKey(), !k.isEmpty else { throw GeminiAPIError(category: .noAPIKey) }
        return k
    }

    public func transcribe(_ input: AudioChunkInput, options: TranscriptionOptions) async throws -> RawTranscriptionResponse {
        try builder.validate(options)  // 禁用語言：不產生任何 HTTP 呼叫
        let key = try requireKey()
        let data = try Data(contentsOf: input.fileURL)
        let mime = input.format.mimeType
        let started = Date()

        var uploaded: GeminiFile? = nil
        let source: TranscriptionAudioSource
        if options.allowInline && data.count <= GeminiRequestBuilder.inlineMaxBytes {
            source = .inline(data)
        } else {
            let f = try await files.upload(data: data, mimeType: mime, displayName: input.displayName, key: key,
                                           timeout: options.uploadTimeoutSeconds, chunkIndex: input.chunkIndex)
            uploaded = f
            source = .uri(f.uri)
        }
        do {
            let (req, _) = try builder.transcriptionRequest(options: options, audio: source, mimeType: mime, key: key)
            let resp = try await sender.send(req, chunkIndex: input.chunkIndex)
            guard (try? JSONSerialization.jsonObject(with: resp.body)) != nil else {
                throw GeminiAPIError(category: .decoding, httpStatus: resp.statusCode, serverMessage: "回應不是 JSON", rawBody: resp.body)
            }
            let usage = Self.parseUsage(resp.body)
            log.log(LogEntry(event: "transcribed", chunkIndex: input.chunkIndex, tokens: usage?.totalTokens))
            await cleanup(uploaded, key: key, chunkIndex: input.chunkIndex)
            return RawTranscriptionResponse(httpStatus: resp.statusCode, body: resp.body, elapsed: Date().timeIntervalSince(started), usage: usage)
        } catch {
            await cleanup(uploaded, key: key, chunkIndex: input.chunkIndex)
            throw error
        }
    }

    /// 取消時仍要送出 DELETE：用 detached task（不繼承取消狀態）
    func cleanup(_ file: GeminiFile?, key: SecretString, chunkIndex: Int) async {
        guard let file else { return }
        let files = self.files
        await Task.detached { await files.delete(name: file.name, key: key, chunkIndex: chunkIndex) }.value
    }

    public func testConnection(modelID: String) async -> ConnectionTestResult {
        guard let key = try? keyProvider.currentAPIKey(), !key.isEmpty else { return .noKey }
        do {
            _ = try await sender.send(builder.listModelsRequest(key: key), retry: false)
        } catch let e as GeminiAPIError {
            switch e.category {
            case .authentication: return .invalidKey(e.serverMessage)
            case .network: return .network(e.serverMessage)
            case .badRequest where e.serverMessage.localizedCaseInsensitiveContains("API key"): return .invalidKey(e.serverMessage)
            default: return .unknown(e.httpStatus ?? 0)
            }
        } catch {
            return .network(error.localizedDescription)
        }
        // 盡力查模型 ID；只當提示
        if let resp = try? await sender.transport.send(builder.getModelRequest(modelID: modelID, key: key)), resp.statusCode == 404 {
            return .okModelNotListed
        }
        return .ok
    }

    static func parseUsage(_ body: Data) -> UsageSummary? {
        guard let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any], let u = root["usage"] as? [String: Any] else { return nil }
        func int(_ v: Any?) -> Int { (v as? NSNumber)?.intValue ?? 0 }
        let audio = (u["input_tokens_by_modality"] as? [[String: Any]])?.first { $0["modality"] as? String == "audio" }.map { int($0["tokens"]) } ?? 0
        return UsageSummary(audioInputTokens: audio, totalInputTokens: int(u["total_input_tokens"]),
                            totalOutputTokens: int(u["total_output_tokens"]), totalTokens: int(u["total_tokens"]))
    }
}

/// 給摘要模組用：自動加上認證 header＋重試
public struct GeminiAuthenticatedTransport: GeminiAuthorizedTransport {
    let builder: GeminiRequestBuilder
    let keyProvider: any APIKeyProviding
    let sender: RetryingSender

    public init(transport: any HTTPTransport, keyProvider: any APIKeyProviding, builder: GeminiRequestBuilder = GeminiRequestBuilder(),
                retryPolicy: RetryPolicy = RetryPolicy(), sleeper: any Sleeper = TaskSleeper(), log: any LogSink = NullLogSink()) {
        self.builder = builder; self.keyProvider = keyProvider
        sender = RetryingSender(transport: transport, policy: retryPolicy, sleeper: sleeper, log: log)
    }

    /// 回傳任何 HTTP 狀態（4xx 由呼叫端判斷）；只有可重試錯誤會重試
    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        guard let key = try keyProvider.currentAPIKey(), !key.isEmpty else { throw GeminiAPIError(category: .noAPIKey) }
        let authed = builder.authorize(request, key: key)
        do {
            return try await sender.send(authed)
        } catch let e as GeminiAPIError where e.httpStatus != nil && !e.isRetryable {
            return HTTPResponse(statusCode: e.httpStatus!, body: e.rawBody ?? Data(e.serverMessage.utf8))
        }
    }

    public var baseURL: URL { builder.baseURL }
}
