import Foundation

// MARK: - HTTP

public struct HTTPRequest: Sendable, Equatable {
    public var url: URL
    public var method: String
    public var headers: [String: String]
    public var body: Data?
    public var timeout: TimeInterval

    public init(url: URL, method: String = "GET", headers: [String: String] = [:], body: Data? = nil, timeout: TimeInterval = 60) {
        self.url = url; self.method = method; self.headers = headers; self.body = body; self.timeout = timeout
    }

    public func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

public struct HTTPResponse: Sendable, Equatable {
    public var statusCode: Int
    public var headers: [String: String]
    public var body: Data

    public init(statusCode: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.statusCode = statusCode; self.headers = headers; self.body = body
    }

    public func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

/// 所有網路呼叫的唯一出口（可注入；測試用 MockHTTPTransport）
public protocol HTTPTransport: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

/// 已加上認證 header 的 Gemini 傳輸層（摘要模組透過此 protocol 送請求，不直接接觸 Key）
public protocol GeminiAuthorizedTransport: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

// MARK: - 時間

public protocol Sleeper: Sendable {
    func sleep(seconds: Double) async throws
}

public struct TaskSleeper: Sleeper {
    public init() {}
    public func sleep(seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }
}

public protocol Clock: Sendable { func now() -> Date }
public struct SystemClock: Clock { public init() {}; public func now() -> Date { Date() } }

// MARK: - 日誌

public struct LogEntry: Sendable, Equatable {
    public var method: String
    public var path: String
    public var status: Int?
    public var elapsed: TimeInterval?
    public var chunkIndex: Int?
    public var tokens: Int?
    public var event: String

    public init(event: String, method: String = "", path: String = "", status: Int? = nil, elapsed: TimeInterval? = nil, chunkIndex: Int? = nil, tokens: Int? = nil) {
        self.event = event; self.method = method; self.path = path; self.status = status; self.elapsed = elapsed
        self.chunkIndex = chunkIndex; self.tokens = tokens
    }

    public var rendered: String {
        var parts = [event]
        if !method.isEmpty { parts.append(method) }
        if !path.isEmpty { parts.append(path) }
        if let status { parts.append("status=\(status)") }
        if let elapsed { parts.append(String(format: "elapsed=%.2fs", elapsed)) }
        if let chunkIndex { parts.append("chunk=\(chunkIndex)") }
        if let tokens { parts.append("tokens=\(tokens)") }
        return parts.joined(separator: " ")
    }
}

/// 只允許記錄方法、路徑（不含 query）、狀態、耗時、chunk 序號、token 數
public protocol LogSink: Sendable { func log(_ entry: LogEntry) }

public struct NullLogSink: LogSink { public init() {}; public func log(_ entry: LogEntry) {} }

#if canImport(os)
import os
public struct OSLogSink: LogSink {
    private let logger = Logger(subsystem: "MeetingNotes", category: "pipeline")
    public init() {}
    public func log(_ entry: LogEntry) {
        logger.info("\(entry.rendered, privacy: .private)")
    }
}
#endif

// MARK: - 秘密

/// API Key 的型別保護：任何描述／編碼皆輸出 "<redacted>"
public struct SecretString: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable, Codable {
    private let storage: String
    public init(_ value: String) { storage = value }
    public func withUnsafeValue<T>(_ body: (String) throws -> T) rethrows -> T { try body(storage) }
    public var description: String { "<redacted>" }
    public var debugDescription: String { "<redacted>" }
    public var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
    public var isEmpty: Bool { storage.isEmpty }
    /// 僅供 UI 顯示「已儲存（結尾 xxxx）」
    public var lastFour: String { String(storage.suffix(4)) }
    public init(from decoder: Decoder) throws { storage = "" ; _ = decoder }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer(); try c.encode("<redacted>")
    }
}

public enum SecretStoreError: Error, Equatable, Sendable {
    case unavailable(OSStatusCode: Int32)
    case unexpected(OSStatusCode: Int32)
}

public protocol SecretStore: Sendable {
    func save(_ secret: SecretString) throws
    func load() throws -> SecretString?
    func delete() throws
}

public protocol APIKeyProviding: Sendable {
    func currentAPIKey() throws -> SecretString?
}

public struct SecretStoreKeyProvider: APIKeyProviding {
    let store: any SecretStore
    public init(store: any SecretStore) { self.store = store }
    public func currentAPIKey() throws -> SecretString? { try store.load() }
}

public struct StaticKeyProvider: APIKeyProviding {
    let key: SecretString?
    public init(_ key: SecretString?) { self.key = key }
    public func currentAPIKey() throws -> SecretString? { key }
}

/// 遮蔽任何形如 AIza... 的字串與已儲存 Key 的明文
public struct Redactor: Sendable {
    public var knownSecrets: [SecretString]
    public init(knownSecrets: [SecretString] = []) { self.knownSecrets = knownSecrets }

    public func redact(_ text: String) -> String {
        var out = text
        for s in knownSecrets where !s.isEmpty {
            s.withUnsafeValue { v in out = out.replacingOccurrences(of: v, with: "***") }
        }
        if let re = try? NSRegularExpression(pattern: "AIza[0-9A-Za-z_\\-]{20,}") {
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "***")
        }
        return out
    }
}

// MARK: - 轉錄

public struct TranscriptionOptions: Equatable, Sendable {
    public var modelID: String
    public var diarization: Bool
    public var wordTimestamps: Bool
    public var customVocabulary: [String]
    public var languageCodes: [String]?
    public var store: Bool
    public var allowInline: Bool
    public var uploadTimeoutSeconds: Double
    public var transcribeTimeoutSeconds: Double

    public init(modelID: String = AppSettings.defaultSTTModelID, diarization: Bool = true, wordTimestamps: Bool = true,
                customVocabulary: [String] = [], languageCodes: [String]? = nil, store: Bool = false,
                allowInline: Bool = false, uploadTimeoutSeconds: Double = 120, transcribeTimeoutSeconds: Double = 180) {
        self.modelID = modelID; self.diarization = diarization; self.wordTimestamps = wordTimestamps
        self.customVocabulary = customVocabulary; self.languageCodes = languageCodes; self.store = store
        self.allowInline = allowInline; self.uploadTimeoutSeconds = uploadTimeoutSeconds
        self.transcribeTimeoutSeconds = transcribeTimeoutSeconds
    }
}

public struct AudioChunkInput: Sendable {
    public var fileURL: URL
    public var format: UploadAudioFormat
    public var chunkIndex: Int
    public init(fileURL: URL, format: UploadAudioFormat, chunkIndex: Int) {
        self.fileURL = fileURL; self.format = format; self.chunkIndex = chunkIndex
    }
    /// 上傳 display_name：不含會議標題或個資
    public var displayName: String { String(format: "chunk-%03d", chunkIndex) }
}

public struct RawTranscriptionResponse: Sendable {
    public let httpStatus: Int
    public let body: Data
    public let elapsed: TimeInterval
    public let usage: UsageSummary?
    public init(httpStatus: Int, body: Data, elapsed: TimeInterval, usage: UsageSummary?) {
        self.httpStatus = httpStatus; self.body = body; self.elapsed = elapsed; self.usage = usage
    }
}

public enum ConnectionTestResult: Equatable, Sendable {
    case ok
    case okModelNotListed
    case invalidKey(String)
    case network(String)
    case unknown(Int)
    case noKey

    public var message: String {
        switch self {
        case .ok: return "Key 可用"
        case .okModelNotListed: return "Key 可用（但找不到此模型 ID，請確認設定）"
        case .invalidKey: return "API Key 無效或沒有權限"
        case .network(let m): return "網路錯誤：\(m)"
        case .unknown(let s): return "其他錯誤（HTTP \(s)）"
        case .noKey: return "尚未設定 API Key"
        }
    }
}

public protocol TranscriptionService: Sendable {
    func transcribe(_ input: AudioChunkInput, options: TranscriptionOptions) async throws -> RawTranscriptionResponse
    func testConnection(modelID: String) async -> ConnectionTestResult
}

public protocol TranscriptResponseParsing: Sendable {
    func parse(_ data: Data, chunkOffset: Double, chunkIndex: Int) throws -> ParsedChunkTranscript
}

// MARK: - 繁中

public enum ConverterIdentifier {
    public static let openCC = "opencc-s2twp"
    public static let passthrough = "passthrough"
    public static let degraded = "degraded-char-map"
}

public protocol TraditionalChineseConverting: Sendable {
    func convert(_ text: String) -> String
    var identifier: String { get }
}

public struct PassthroughConverter: TraditionalChineseConverting {
    public init() {}
    public func convert(_ text: String) -> String { text }
    public var identifier: String { ConverterIdentifier.passthrough }
}

// MARK: - 摘要

public struct SummaryRequest: Sendable {
    public var meetingTitle: String
    public var meetingDate: Date
    public var transcript: TranscriptDocument
    public var templateID: String
    public var customPrompt: String?
    public var modelID: String
    public var vocabulary: [String]
    public var maxInputCharacters: Int

    public init(meetingTitle: String, meetingDate: Date, transcript: TranscriptDocument, templateID: String = "default",
                customPrompt: String? = nil, modelID: String = AppSettings.defaultSummaryModelID, vocabulary: [String] = [],
                maxInputCharacters: Int = 150_000) {
        self.meetingTitle = meetingTitle; self.meetingDate = meetingDate; self.transcript = transcript
        self.templateID = templateID; self.customPrompt = customPrompt; self.modelID = modelID
        self.vocabulary = vocabulary; self.maxInputCharacters = maxInputCharacters
    }
}

public protocol MeetingSummarizing: Sendable {
    func summarize(_ request: SummaryRequest) async throws -> MeetingSummary
}

// MARK: - 持久化

public struct MarkdownExportOptions: Equatable, Sendable {
    public var includeSummary: Bool
    public var includeTranscript: Bool
    public init(includeSummary: Bool = true, includeTranscript: Bool = true) {
        self.includeSummary = includeSummary; self.includeTranscript = includeTranscript
    }
}

public protocol MeetingStore: Sendable {
    func list() async throws -> [MeetingRecord]
    func load(id: MeetingRecord.ID) async throws -> MeetingBundle
    func save(_ bundle: MeetingBundle) async throws
    func saveRecord(_ record: MeetingRecord) async throws
    func saveTranscript(_ transcript: TranscriptDocument, meetingID: UUID) async throws
    func saveSummary(_ summary: MeetingSummary, meetingID: UUID) async throws
    func delete(id: MeetingRecord.ID) async throws
    func saveRawResponse(_ data: Data, meetingID: UUID, chunkIndex: Int) async throws
    func loadRawResponses(meetingID: UUID) async throws -> [Int: Data]
    func clearRawResponses(meetingID: UUID) async throws
    func exportMarkdown(id: MeetingRecord.ID, options: MarkdownExportOptions) async throws -> String
    func meetingDirectory(id: UUID) -> URL
}

// MARK: - 主流程

public struct MeetingJob: Sendable {
    public var meetingID: UUID
    public var audio: AudioAsset
    public var audioFileURL: URL
    public var chunkDirectory: URL
    public var options: TranscriptionOptions
    public var chunking: ChunkingConfig
    public var alignment: AlignmentConfig
    public var maxConcurrentChunks: Int
    public var keepChunkFiles: Bool

    public init(meetingID: UUID, audio: AudioAsset, audioFileURL: URL, chunkDirectory: URL, options: TranscriptionOptions,
                chunking: ChunkingConfig = ChunkingConfig(), alignment: AlignmentConfig = AlignmentConfig(),
                maxConcurrentChunks: Int = 1, keepChunkFiles: Bool = false) {
        self.meetingID = meetingID; self.audio = audio; self.audioFileURL = audioFileURL; self.chunkDirectory = chunkDirectory
        self.options = options; self.chunking = chunking; self.alignment = alignment
        self.maxConcurrentChunks = maxConcurrentChunks; self.keepChunkFiles = keepChunkFiles
    }
}

public enum ChunkState: Equatable, Sendable { case pending, running(PipelineStage), done, failed(String) }

public struct PipelineProgress: Equatable, Sendable {
    public var stage: PipelineStage
    public var chunkPlans: [ChunkPlan]
    public var chunkStates: [Int: ChunkState]
    public init(stage: PipelineStage, chunkPlans: [ChunkPlan] = [], chunkStates: [Int: ChunkState] = [:]) {
        self.stage = stage; self.chunkPlans = chunkPlans; self.chunkStates = chunkStates
    }
}

public protocol TranscriptionOrchestrating: Sendable {
    func run(_ job: MeetingJob, progress: @escaping @Sendable (PipelineProgress) -> Void) async throws -> TranscriptDocument
}

public enum PipelineError: Error, Equatable, Sendable, LocalizedError {
    case chunkFailed(stage: PipelineStage, chunkIndex: Int, message: String)
    case noAPIKey
    case privacyNotAcknowledged
    case readOnly
    case missingTranscript

    public var errorDescription: String? {
        switch self {
        case let .chunkFailed(stage, idx, message): return "第 \(idx + 1) 段在「\(stage.displayName)」失敗：\(message)"
        case .noAPIKey: return "尚未設定 Gemini API Key"
        case .privacyNotAcknowledged: return "請先閱讀並同意隱私說明"
        case .readOnly: return "此會議由較新版本的 App 建立，唯讀"
        case .missingTranscript: return "尚無逐字稿"
        }
    }
}

/// 6.1 的禁用語言代碼（D-06：此字面值只能出現在這裡與測試）
public enum ForbiddenLanguageCodes {
    public static let all: [String] = ["cmn-Hans-CN"]
    public static func isForbidden(_ code: String) -> Bool {
        let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return all.contains { $0.lowercased() == normalized }
    }
}

/// 5.3 設定頁常駐警告（逐字）
public enum PaidTierWarning {
    public static let line1 = "⚠️ 機密會議請使用付費層（Paid Tier）API Key。"
    public static let line2 = "免費層（Free Tier）上傳的內容可能被 Google 用於改進產品，並可能由人工審閱。"
    public static let line3 = "本 App 無法判斷你的 Key 屬於免費層或付費層，請自行確認你的 Google Cloud 專案已啟用計費。"
    public static let text = [line1, line2, line3].joined(separator: "\n")
    public static let termsURL = URL(string: "https://ai.google.dev/gemini-api/terms")!
}

public enum PrivacyNotice {
    public static let dataSentList = "本 App 只會把以下資料直接傳送給 Google Gemini API（無任何中介伺服器）：\n1. 音訊（或其切片）\n2. 產生摘要時的逐字稿文字\n除此之外不傳送任何資料。"
    public static let firstUseConsent = "音訊與逐字稿將傳送給 Google 進行轉錄與摘要。機密會議請使用付費層（Paid Tier）API Key。"
}
