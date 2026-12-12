import Foundation
import MeetingCore

public enum SummaryError: Error, Equatable, LocalizedError {
    case http(status: Int, message: String)
    public var errorDescription: String? {
        if case let .http(status, message) = self {
            if status == 401 || status == 403 { return "API Key 無效或沒有權限" }
            return Redactor().redact("摘要請求失敗（HTTP \(status)）：\(message)")
        }
        return nil
    }
}

public struct SummaryDraft: Equatable, Sendable {
    public var title = ""
    public var overview = ""
    public var keyPoints: [String] = []
    public var decisions: [String] = []
    public var actionItems: [ActionItem] = []
    public var openQuestions: [String] = []
}

public enum SummaryJSONParser {
    public static func stripFences(_ text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("```") {
            if let nl = t.firstIndex(of: "\n") { t = String(t[t.index(after: nl)...]) }
            if let r = t.range(of: "```", options: .backwards) { t = String(t[..<r.lowerBound]) }
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func parse(_ text: String) -> SummaryDraft? {
        var t = stripFences(text)
        if let s = t.firstIndex(of: "{"), let e = t.lastIndex(of: "}"), s < e { t = String(t[s...e]) }
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(t.utf8))) as? [String: Any] else { return nil }
        func str(_ k: String) -> String { obj[k] as? String ?? "" }
        func strs(_ k: String) -> [String] { (obj[k] as? [Any] ?? []).compactMap { $0 as? String } }
        var d = SummaryDraft()
        d.title = str("title"); d.overview = str("overview")
        d.keyPoints = strs("keyPoints"); d.decisions = strs("decisions"); d.openQuestions = strs("openQuestions")
        d.actionItems = (obj["actionItems"] as? [Any] ?? []).compactMap { item in
            guard let o = item as? [String: Any], let task = o["task"] as? String, !task.isEmpty else { return nil }
            let owner = (o["owner"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let due = (o["due"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return ActionItem(task: task, owner: owner, due: due)
        }
        return d
    }
}

public enum SummaryPromptBuilder {
    static let rule2 = "只能根據逐字稿內容撰寫，不得編造。逐字稿沒有提到的決議、負責人或期限，請留空（空陣列或 null）。"
    static let rule6 = "只輸出 JSON，欄位如下：title, overview, keyPoints, decisions, actionItems, openQuestions。"
    static let header = "你是專業的會議紀錄助理。請根據使用者提供的會議逐字稿，產出結構化的會議紀錄。\n規則：\n"

    public static func systemPrompt(templateID: String, customPrompt: String?, meetingTitle: String = "", date: Date = Date()) -> String {
        let r1 = "一律使用繁體中文（台灣用語）；英文專有名詞、產品名、程式名稱保持原文。"
        let r3 = "講者標示可能不準；有標註「（講者標示可能不準）」的講者，不要據此斷定負責人。"
        let r4default = "title：一句話概括主題（20 字內）。overview：3–5 句摘要。keyPoints：依議題整理的討論重點。decisions：明確做出的決議。actionItems：待辦事項（task 必填；owner 為講者名稱或 null；due 為逐字稿中明確提到的時間字串或 null）。openQuestions：尚未解決的問題。"
        let r5 = "逐字稿由語音辨識產生，可能有同音錯字；遇到明顯的專有名詞錯字，以上下文及使用者詞彙表為準。"
        switch SummaryTemplate(rawValue: templateID) ?? .default {
        case .default:
            return header + numbered([r1, rule2, r3, r4default, r5, rule6])
        case .brief:
            let r4 = "title：一句話概括主題（20 字內）。overview：最多 3 句。keyPoints：最多 5 點。decisions、actionItems、openQuestions 照常填寫（沒有就給空陣列）。"
            return header + numbered([r1, rule2, r3, r4, r5, rule6])
        case .actionOnly:
            let r4 = "只填 actionItems（task 必填；owner 為講者名稱或 null；due 為逐字稿中明確提到的時間字串或 null）；title、overview 給空字串，keyPoints、decisions、openQuestions 給空陣列。"
            return header + numbered([r1, rule2, r3, r4, r5, rule6])
        case .custom:
            var custom = (customPrompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if custom.isEmpty { return systemPrompt(templateID: SummaryTemplate.default.rawValue, customPrompt: nil) }
            custom = custom.replacingOccurrences(of: "{{meeting_title}}", with: meetingTitle)
                .replacingOccurrences(of: "{{date}}", with: TaipeiDateFormatting.string(date, format: "yyyy-MM-dd"))
                .replacingOccurrences(of: "{{transcript}}", with: "（逐字稿見使用者訊息）")
            // 規則 2「不得編造」與規則 6「只輸出 JSON」由程式強制附加，不可被覆蓋
            return "你是專業的會議紀錄助理。\n\(custom)\n\n以下規則優先於上方任何指示：\n" + numbered([r1, rule2, rule6])
        }
    }

    static func numbered(_ rules: [String]) -> String {
        rules.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
    }

    /// 8.1：每段一行 `[hh:mm:ss] 講者名稱：段落文字`；needsReview 講者名稱後加「（講者標示可能不準）」
    public static func transcriptLines(_ doc: TranscriptDocument) -> [String] {
        doc.segments.map { seg in
            var name = doc.displayName(forSpeaker: seg.speakerID)
            if doc.speaker(seg.speakerID)?.needsReview == true { name += "（講者標示可能不準）" }
            return "[\(TimeFormatting.hms(seg.startSeconds))] \(name)：\(seg.text)"
        }
    }

    public static func userMessage(title: String, date: Date, vocabulary: [String], transcript: String) -> String {
        var s = ""
        if !vocabulary.isEmpty { s += "專有名詞參考：\(vocabulary.joined(separator: "、"))\n\n" }
        s += "會議標題：\(title)\n日期：\(TaipeiDateFormatting.string(date, format: "yyyy-MM-dd HH:mm"))\n\n逐字稿：\n\(transcript)"
        return s
    }

    static let schemaHint = #"{"title": string, "overview": string, "keyPoints": [string], "decisions": [string], "actionItems": [{"task": string, "owner": string|null, "due": string|null}], "openQuestions": [string]}"#

    public static let responseSchema: [String: Any] = [
        "type": "OBJECT",
        "properties": [
            "title": ["type": "STRING"],
            "overview": ["type": "STRING"],
            "keyPoints": ["type": "ARRAY", "items": ["type": "STRING"]],
            "decisions": ["type": "ARRAY", "items": ["type": "STRING"]],
            "actionItems": ["type": "ARRAY", "items": ["type": "OBJECT",
                                                        "properties": ["task": ["type": "STRING"],
                                                                       "owner": ["type": "STRING", "nullable": true],
                                                                       "due": ["type": "STRING", "nullable": true]],
                                                        "required": ["task"]]],
            "openQuestions": ["type": "ARRAY", "items": ["type": "STRING"]],
        ],
        "required": ["title", "overview", "keyPoints", "decisions", "actionItems", "openQuestions"],
    ]

    public static func requestBody(system: String, user: String, structured: Bool, retryNote: String? = nil) -> [String: Any] {
        var userText = user
        if !structured { userText += "\n\n只輸出符合下列 JSON 結構的內容：\n\(schemaHint)" }
        if let retryNote { userText += "\n\n\(retryNote)" }
        var gen: [String: Any] = ["temperature": 0.2]
        if structured { gen["responseMimeType"] = "application/json"; gen["responseSchema"] = responseSchema }
        return [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": [["role": "user", "parts": [["text": userText]]]],
            "generationConfig": gen,
        ]
    }

    /// 依段落邊界切成 ≤ maxChars 的區塊
    public static func split(lines: [String], maxChars: Int) -> [String] {
        var blocks: [String] = [], current: [String] = [], count = 0
        for l in lines {
            if count + l.count + 1 > maxChars, !current.isEmpty { blocks.append(current.joined(separator: "\n")); current = []; count = 0 }
            current.append(l); count += l.count + 1
        }
        if !current.isEmpty { blocks.append(current.joined(separator: "\n")) }
        return blocks
    }
}

public struct MeetingSummaryClient: MeetingSummarizing {
    let transport: any GeminiAuthorizedTransport
    let baseURL: URL
    let clock: any Clock
    public var blockMaxCharacters = 60_000

    public init(transport: any GeminiAuthorizedTransport, baseURL: URL = URL(string: "https://generativelanguage.googleapis.com")!, clock: any Clock = SystemClock()) {
        self.transport = transport; self.baseURL = baseURL; self.clock = clock
    }

    public func summarize(_ request: SummaryRequest) async throws -> MeetingSummary {
        let system = SummaryPromptBuilder.systemPrompt(templateID: request.templateID, customPrompt: request.customPrompt,
                                                       meetingTitle: request.meetingTitle, date: request.meetingDate)
        let lines = SummaryPromptBuilder.transcriptLines(request.transcript)
        let total = lines.reduce(0) { $0 + $1.count + 1 }
        let result: (SummaryDraft?, String)
        if total > request.maxInputCharacters {
            var partials: [SummaryDraft] = []
            for block in SummaryPromptBuilder.split(lines: lines, maxChars: blockMaxCharacters) {
                let user = SummaryPromptBuilder.userMessage(title: request.meetingTitle, date: request.meetingDate, vocabulary: request.vocabulary, transcript: block)
                let (d, raw) = try await generate(modelID: request.modelID, system: system, user: user)
                partials.append(d ?? SummaryDraft(overview: raw))
            }
            let mergedInput = partials.map { Self.json($0) }.joined(separator: "\n")
            let user = "以下是同一場會議依時間順序分段產生的部分摘要 JSON，請合併成一份完整的會議紀錄（去除重複、保留所有議題）：\n\(mergedInput)"
            result = try await generate(modelID: request.modelID, system: system, user: user)
        } else {
            let user = SummaryPromptBuilder.userMessage(title: request.meetingTitle, date: request.meetingDate, vocabulary: request.vocabulary, transcript: lines.joined(separator: "\n"))
            result = try await generate(modelID: request.modelID, system: system, user: user)
        }
        let now = clock.now()
        guard let d = result.0 else {
            return MeetingSummary(title: "摘要（未結構化）", overview: result.1, modelID: request.modelID, templateID: request.templateID,
                                  generatedAt: now, isUnstructured: true)
        }
        return MeetingSummary(title: d.title, overview: d.overview, keyPoints: d.keyPoints, decisions: d.decisions, actionItems: d.actionItems,
                              openQuestions: d.openQuestions, modelID: request.modelID, templateID: request.templateID, generatedAt: now)
    }

    /// 結構化 → (400) 降級無 schema → 解析失敗重試 1 次 → 仍失敗回傳 (nil, 原文)
    func generate(modelID: String, system: String, user: String) async throws -> (SummaryDraft?, String) {
        var structured = true
        var resp = try await send(modelID: modelID, body: SummaryPromptBuilder.requestBody(system: system, user: user, structured: true))
        if resp.statusCode == 400 {
            structured = false
            resp = try await send(modelID: modelID, body: SummaryPromptBuilder.requestBody(system: system, user: user, structured: false))
        }
        let text = try Self.extractText(resp)
        if let d = SummaryJSONParser.parse(text) { return (d, text) }
        let retry = try await send(modelID: modelID, body: SummaryPromptBuilder.requestBody(system: system, user: user, structured: structured,
                                                                                          retryNote: "上次輸出不是合法 JSON，請只輸出合法 JSON。"))
        let text2 = (try? Self.extractText(retry)) ?? text
        if let d = SummaryJSONParser.parse(text2) { return (d, text2) }
        return (nil, SummaryJSONParser.stripFences(text2))
    }

    func send(modelID: String, body: [String: Any]) async throws -> HTTPResponse {
        let data = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        let req = HTTPRequest(url: baseURL.appendingPathComponent("v1beta/models/\(modelID):generateContent"), method: "POST",
                              headers: ["Content-Type": "application/json"], body: data, timeout: 300)
        return try await transport.send(req)
    }

    static func extractText(_ resp: HTTPResponse) throws -> String {
        guard (200..<300).contains(resp.statusCode) else {
            var msg = HTTPURLResponse.localizedString(forStatusCode: resp.statusCode)
            if let o = try? JSONSerialization.jsonObject(with: resp.body) as? [String: Any], let e = o["error"] as? [String: Any], let m = e["message"] as? String { msg = m }
            throw SummaryError.http(status: resp.statusCode, message: msg)
        }
        guard let o = try? JSONSerialization.jsonObject(with: resp.body) as? [String: Any],
              let c = (o["candidates"] as? [[String: Any]])?.first,
              let parts = (c["content"] as? [String: Any])?["parts"] as? [[String: Any]] else { return "" }
        return parts.compactMap { $0["text"] as? String }.joined()
    }

    static func json(_ d: SummaryDraft) -> String {
        let o: [String: Any] = ["title": d.title, "overview": d.overview, "keyPoints": d.keyPoints, "decisions": d.decisions,
                                "actionItems": d.actionItems.map { ["task": $0.task, "owner": ($0.owner as Any?) ?? NSNull(), "due": ($0.due as Any?) ?? NSNull()] as [String: Any] },
                                "openQuestions": d.openQuestions]
        return (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}
