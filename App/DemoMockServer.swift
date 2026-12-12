#if DEBUG
import Foundation
import MeetingCore
import GeminiClient

/// Debug 專用：以 MockHTTPTransport 模擬 Gemini（D-12 煙霧流程）。Release 不含此檔內容。
final class DemoMockServer: @unchecked Sendable {
    static let shared = DemoMockServer()
    let transport = MockHTTPTransport()
    private var counter = 0
    private let lock = NSLock()

    init() { transport.handler = { [unowned self] in self.route($0) } }

    private func route(_ req: HTTPRequest) -> MockHTTPTransport.Step? {
        let path = req.url.path
        func ok(_ body: String, headers: [String: String] = [:]) -> MockHTTPTransport.Step {
            .response(HTTPResponse(statusCode: 200, headers: headers, body: Data(body.utf8)))
        }
        if path.hasSuffix("/upload/v1beta/files") {
            let n = lock.withLock { counter += 1; return counter }
            return ok("{}", headers: ["x-goog-upload-url": "https://generativelanguage.googleapis.com/upload-session/\(n)"])
        }
        if path.contains("/upload-session/") {
            let id = path.split(separator: "/").last ?? "0"
            return ok(#"{"file":{"name":"files/demo\#(id)","uri":"https://generativelanguage.googleapis.com/v1beta/files/demo\#(id)","mimeType":"audio/m4a","sizeBytes":"1","state":"ACTIVE"}}"#)
        }
        if path.hasSuffix("/v1beta/interactions") { return .response(HTTPResponse(statusCode: 200, body: Self.transcriptResponse())) }
        if path.contains(":generateContent") {
            let summary = #"{"title":"示范会议：软件上线","overview":"团队讨论了软件上线时程与服务器预算。","keyPoints":["上线时程","服务器预算"],"decisions":["下周五上线"],"actionItems":[{"task":"准备发布说明","owner":"讲者 1","due":"下周三"}],"openQuestions":["是否需要增加测试人力？"]}"#
            let body: [String: Any] = ["candidates": [["content": ["parts": [["text": summary]], "role": "model"]]]]
            return .response(HTTPResponse(statusCode: 200, body: try! JSONSerialization.data(withJSONObject: body)))
        }
        if req.method == "DELETE" || path.contains("/v1beta/models") { return ok("{}") }
        return .response(HTTPResponse(statusCode: 404))
    }

    /// 與真實回應同形狀（簡體、spk:N、UTF-8 byte offset、"12s" 整秒）
    static func transcriptResponse() -> Data {
        let turns: [(String, Double, String)] = [("spk:0", 0.4, "大家好，我们今天讨论软件上线的时程。"), ("spk:1", 5.2, "服务器的预算已经确认了吗？"),
                                                  ("spk:0", 9.0, "确认了，下周五上线没问题。"), ("spk:1", 13.0, "好，那我准备发布说明。")]
        var text = "", anns: [[String: Any]] = []
        func fmt(_ x: Double) -> String { abs(x - x.rounded()) < 1e-9 ? "\(Int(x.rounded()))s" : String(format: "%.3fs", x) }
        for (spk, start, sentence) in turns {
            var t = start
            var tokens: [String] = []
            for ch in sentence { if ch.isPunctuation, !tokens.isEmpty { tokens[tokens.count - 1].append(ch) } else { tokens.append(String(ch)) } }
            if !text.isEmpty { text += " " }
            for tok in tokens {
                let s = text.utf8.count; text += tok
                anns.append(["start_index": s, "end_index": text.utf8.count, "text": tok, "start_offset": fmt(t), "end_offset": fmt(t + 0.24),
                             "speaker": spk, "language_code": "zh", "type": "word_info"])
                t = ((t + 0.24) * 100).rounded() / 100
            }
        }
        let root: [String: Any] = ["id": "<redacted>", "status": "completed", "object": "interaction", "model": "gemini-transcribe-1",
                                   "usage": ["total_tokens": 520, "total_input_tokens": 451, "input_tokens_by_modality": [["modality": "audio", "tokens": 450], ["modality": "text", "tokens": 1]], "total_output_tokens": 69],
                                   "steps": [["type": "model_output", "content": [["type": "text", "text": text, "annotations": anns]]]]]
        return try! JSONSerialization.data(withJSONObject: root)
    }
}
#endif
