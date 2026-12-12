import Foundation
import MeetingCore
import GeminiClient

public enum Fixtures {
    public static func data(_ name: String) -> Data {
        let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")!
        return try! Data(contentsOf: url)
    }
    public static func string(_ name: String) -> String { String(data: data(name), encoding: .utf8)! }
    public static func json(_ name: String) -> [String: Any] { try! JSONSerialization.jsonObject(with: data(name)) as! [String: Any] }

    /// FX-2〜FX-5 是 content[0] 片段；包裝同 FX-1
    public static func envelope(content: [String: Any], status: String? = "completed") -> Data {
        var root = json("FX-1_multispeaker.json")
        var c = content
        c["type"] = "text"
        root["steps"] = [["type": "model_output", "content": [c]]]
        if let status { root["status"] = status } else { root.removeValue(forKey: "status") }
        return try! JSONSerialization.data(withJSONObject: root)
    }
    public static func envelope(fragment name: String) -> Data { envelope(content: json(name)) }

    public static func url(_ name: String) -> URL { Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")! }

    public static func tempDirectory() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("MeetingKitTests-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}

/// 9.2：產生與真實回應同形狀的 Interactions 回應 JSON
public struct SyntheticMeetingBuilder {
    public struct Turn {
        public var truthSpeaker: String
        public var startSeconds: Double
        public var endSeconds: Double
        public var text: String
        public init(_ truthSpeaker: String, _ start: Double, _ end: Double, _ text: String) {
            self.truthSpeaker = truthSpeaker; startSeconds = start; endSeconds = end; self.text = text
        }
    }

    public struct ChunkWindow {
        public var startSeconds: Double
        public var endSeconds: Double
        /// truth → "spk:N"；值為 nil 時省略 speaker 欄位
        public var labelMap: [String: String?]
        public init(_ start: Double, _ end: Double, labelMap: [String: String?]) { startSeconds = start; endSeconds = end; self.labelMap = labelMap }
    }

    public struct Token { public var text: String; public var separatorBefore: Bool; public var start: Double; public var end: Double; public var truth: String }

    public var turns: [Turn]
    public init(turns: [Turn]) { self.turns = turns }

    /// 中文每字一 token、英文單字一 token、標點黏前一 token
    public static func tokenize(_ text: String) -> [(String, Bool)] {
        var out: [(String, Bool)] = []
        var pendingSpace = false
        var inASCIIWord = false
        for ch in text {
            if ch.isWhitespace { pendingSpace = true; inASCIIWord = false; continue }
            let isWordChar = ch.isASCII && (ch.isLetter || ch.isNumber)
            let isPunct = ch.isPunctuation || ch.isSymbol
            if isPunct, !out.isEmpty, !pendingSpace {
                out[out.count - 1].0.append(ch); inASCIIWord = false
            } else if isWordChar, inASCIIWord, !pendingSpace {
                out[out.count - 1].0.append(ch)
            } else {
                out.append((String(ch), pendingSpace)); inASCIIWord = isWordChar
            }
            pendingSpace = false
        }
        return out
    }

    public static func round02(_ x: Double) -> Double { (x / 0.02).rounded() * 0.02 }

    public var tokens: [Token] {
        var out: [Token] = []
        for t in turns {
            let parts = Self.tokenize(t.text)
            guard !parts.isEmpty else { continue }
            let step = (t.endSeconds - t.startSeconds) / Double(parts.count)
            for (i, p) in parts.enumerated() {
                let s = Self.round02(t.startSeconds + step * Double(i))
                let e = Self.round02(t.startSeconds + step * Double(i + 1))
                out.append(Token(text: p.0, separatorBefore: p.1 || (i == 0 && !out.isEmpty), start: s, end: e, truth: t.truthSpeaker))
            }
        }
        return out.sorted { $0.start < $1.start }
    }

    public static func durationString(_ x: Double) -> String {
        let r = (x * 1000).rounded() / 1000
        if abs(r - r.rounded()) < 1e-9 { return "\(Int(r.rounded()))s" }
        return String(format: "%.3fs", r)
    }

    public func response(window w: ChunkWindow) -> Data {
        var text = ""
        var annotations: [[String: Any]] = []
        for tok in tokens where tok.start >= w.startSeconds - 1e-9 && tok.end <= w.endSeconds + 1e-9 {
            if !text.isEmpty && tok.separatorBefore { text += " " }
            let s = text.utf8.count
            text += tok.text
            var a: [String: Any] = ["start_index": s, "end_index": text.utf8.count, "text": tok.text,
                                    "start_offset": Self.durationString(tok.start - w.startSeconds),
                                    "end_offset": Self.durationString(tok.end - w.startSeconds),
                                    "language_code": "zh", "type": "word_info"]
            if let label = w.labelMap[tok.truth] ?? nil { a["speaker"] = label }
            annotations.append(a)
        }
        let audioTokens = Int(((w.endSeconds - w.startSeconds) * 25).rounded())
        let root: [String: Any] = [
            "id": "<redacted>", "status": "completed",
            "usage": ["total_tokens": audioTokens + 1 + annotations.count, "total_input_tokens": audioTokens + 1,
                      "input_tokens_by_modality": [["modality": "audio", "tokens": audioTokens], ["modality": "text", "tokens": 1]],
                      "total_output_tokens": annotations.count],
            "created": "2026-12-11T06:21:20Z", "updated": "2026-12-11T06:21:20Z", "service_tier": "standard",
            "steps": [["type": "model_output", "content": [["type": "text", "text": text, "annotations": annotations]]]],
            "object": "interaction", "model": "gemini-transcribe-1",
        ]
        return try! JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }
}

/// 模擬 Gemini 端點：依 URL 路由，轉錄回應依序取自佇列
public final class GeminiMockServer: @unchecked Sendable {
    public let transport: MockHTTPTransport
    private let lock = NSLock()
    private var transcriptionQueue: [MockHTTPTransport.Step] = []
    private var fileCounter = 0
    public var generateContentQueue: [MockHTTPTransport.Step] = []

    public init() {
        transport = MockHTTPTransport()
        transport.handler = { [unowned self] req in self.route(req) }
    }

    public func enqueueTranscription(_ body: Data, status: Int = 200) {
        lock.lock(); transcriptionQueue.append(.response(HTTPResponse(statusCode: status, body: body))); lock.unlock()
    }
    public func enqueueTranscription(step: MockHTTPTransport.Step) { lock.lock(); transcriptionQueue.append(step); lock.unlock() }
    public func enqueueSummary(_ step: MockHTTPTransport.Step) { lock.lock(); generateContentQueue.append(step); lock.unlock() }
    public func enqueueSummary(json: String) {
        let body: [String: Any] = ["candidates": [["content": ["parts": [["text": json]], "role": "model"]]]]
        enqueueSummary(.response(HTTPResponse(statusCode: 200, body: try! JSONSerialization.data(withJSONObject: body))))
    }

    public var requests: [HTTPRequest] { transport.requests }
    public func requests(matching path: String, method: String? = nil) -> [HTTPRequest] {
        requests.filter { $0.url.path.contains(path) && (method == nil || $0.method == method) }
    }
    public var transcriptionCalls: Int { requests(matching: "/v1beta/interactions").count }
    public var summaryCalls: Int { requests(matching: ":generateContent").count }

    func route(_ req: HTTPRequest) -> MockHTTPTransport.Step? {
        lock.lock(); defer { lock.unlock() }
        let path = req.url.path
        if path.hasSuffix("/upload/v1beta/files") {
            fileCounter += 1
            return .response(HTTPResponse(statusCode: 200, headers: ["x-goog-upload-url": "https://generativelanguage.googleapis.com/upload-session/\(fileCounter)"]))
        }
        if path.contains("/upload-session/") {
            let id = path.split(separator: "/").last!
            let json = #"{"file":{"name":"files/f\#(id)","uri":"https://generativelanguage.googleapis.com/v1beta/files/f\#(id)","mimeType":"audio/m4a","sizeBytes":"1704663","state":"ACTIVE"}}"#
            return .response(HTTPResponse(statusCode: 200, body: Data(json.utf8)))
        }
        if path.hasSuffix("/v1beta/interactions") {
            return transcriptionQueue.isEmpty ? .response(HTTPResponse(statusCode: 500)) : transcriptionQueue.removeFirst()
        }
        if path.contains(":generateContent") {
            return generateContentQueue.isEmpty ? .response(HTTPResponse(statusCode: 500)) : generateContentQueue.removeFirst()
        }
        if req.method == "DELETE" { return .response(HTTPResponse(statusCode: 200, body: Data("{}".utf8))) }
        if path.contains("/v1beta/models") { return .response(HTTPResponse(statusCode: 200, body: Data("{}".utf8))) }
        return .response(HTTPResponse(statusCode: 404))
    }
}

public struct RecordingSleeper: Sleeper {
    public final class Log: @unchecked Sendable {
        let lock = NSLock(); var values: [Double] = []
        public var all: [Double] { lock.lock(); defer { lock.unlock() }; return values }
    }
    public let log = Log()
    public init() {}
    public func sleep(seconds: Double) async throws {
        try Task.checkCancellation()
        log.lock.withLock { log.values.append(seconds) }
    }
}

public final class RecordingLogSink: LogSink, @unchecked Sendable {
    let lock = NSLock(); var entries: [LogEntry] = []
    public init() {}
    public func log(_ entry: LogEntry) { lock.lock(); entries.append(entry); lock.unlock() }
    public var rendered: String { lock.lock(); defer { lock.unlock() }; return entries.map(\.rendered).joined(separator: "\n") }
}

public struct FixedClock: Clock {
    public let date: Date
    public init(_ date: Date = Date(timeIntervalSince1970: 1_797_000_000)) { self.date = date }
    public func now() -> Date { date }
}

/// I-07：全域攔截 URLSession.shared 的任何請求
public final class NetworkGuardProtocol: URLProtocol {
    nonisolated(unsafe) public static var interceptedCount = 0
    public override class func canInit(with request: URLRequest) -> Bool { interceptedCount += 1; return true }
    public override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    public override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    public override func stopLoading() {}
}

/// 會議資料夾內建一個假音檔，回傳記錄
public func makeTestMeeting(store: any MeetingStore, duration: Double, title: String = "測試會議", container: String = "m4a") async throws -> MeetingRecord {
    let id = UUID()
    let dir = store.meetingDirectory(id: id).appendingPathComponent("audio")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data(repeating: 0, count: 1024).write(to: dir.appendingPathComponent("original.\(container)"))
    let audio = AudioAsset(relativePath: "audio/original.\(container)", originalFilename: "meeting.\(container)", container: container,
                           durationSeconds: duration, byteCount: 1024, source: .imported)
    let record = MeetingRecord(id: id, title: title, createdAt: Date(timeIntervalSince1970: 1_797_000_000), audio: audio)
    try await store.saveRecord(record)
    return record
}
