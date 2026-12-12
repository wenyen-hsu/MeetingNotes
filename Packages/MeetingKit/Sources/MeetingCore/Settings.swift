import Foundation

public enum RecordingPresetKind: String, Codable, CaseIterable, Sendable {
    case standard, highQuality, compact

    public var displayName: String {
        switch self {
        case .standard: return "標準（44.1 kHz／單聲道／96 kbps）"
        case .highQuality: return "高音質（48 kHz／單聲道／128 kbps）"
        case .compact: return "省空間（16 kHz／單聲道／48 kbps，實驗）"
        }
    }
}

public struct RecordingPreset: Codable, Equatable, Sendable {
    public var sampleRate: Double
    public var channels: Int
    public var bitRate: Int
    public init(sampleRate: Double = 44_100, channels: Int = 1, bitRate: Int = 96_000) {
        self.sampleRate = sampleRate; self.channels = channels; self.bitRate = bitRate
    }
    public static let standard = RecordingPreset()
    public static let highQuality = RecordingPreset(sampleRate: 48_000, channels: 1, bitRate: 128_000)
    public static let compact = RecordingPreset(sampleRate: 16_000, channels: 1, bitRate: 48_000)
    public static func preset(_ kind: RecordingPresetKind) -> RecordingPreset {
        switch kind { case .standard: return .standard; case .highQuality: return .highQuality; case .compact: return .compact }
    }
}

public enum SummaryTemplate: String, CaseIterable, Sendable {
    case `default`, brief, actionOnly, custom
    public var displayName: String {
        switch self { case .default: return "預設"; case .brief: return "精簡"; case .actionOnly: return "僅待辦"; case .custom: return "自訂" }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let defaultSTTModelID = "gemini-transcribe-1"
    public static let defaultSummaryModelID = "gemini-3.5-flash-lite"
    public static let vocabularyLimit = 1000

    public var schemaVersion: Int = AppSettings.currentSchemaVersion
    public var sttModelID: String = AppSettings.defaultSTTModelID
    public var summaryModelID: String = AppSettings.defaultSummaryModelID
    public var languageCodes: [String]? = nil
    public var useZhTWHint: Bool = false
    public var chunking: ChunkingConfig = ChunkingConfig()
    public var advancedAllowLongChunks: Bool = false
    public var alignment: AlignmentConfig = AlignmentConfig()
    public var enableOpenCCS2TWP: Bool = true
    public var customVocabulary: [String] = []
    public var summaryTemplateID: String = SummaryTemplate.default.rawValue
    public var customSummaryPrompt: String? = nil
    public var summaryMaxInputCharacters: Int = 150_000
    public var recordingPresetKind: RecordingPresetKind = .standard
    public var uploadTimeoutSeconds: Int = 120
    public var transcribeTimeoutSeconds: Int = 180
    public var maxConcurrentChunks: Int = 1
    public var confirmBeforeEachUpload: Bool = false
    public var keepChunkFilesAfterProcessing: Bool = false
    public var hasAcknowledgedPrivacyNotice: Bool = false
    /// Apple Watch 結束錄音後自動開始轉錄（需已設定 Key、已同意隱私說明、未開啟「每次上傳前確認」）
    public var autoTranscribeAfterWatchStop: Bool = true
    public var estimatedUSDPerAudioMinute: Double = 0.0036
    public var audioInputUSDPerMillionTokens: Double = 1.25
    public var outputUSDPerMillionTokens: Double = 7.50

    public init() {}

    public var recordingPreset: RecordingPreset { RecordingPreset.preset(recordingPresetKind) }
    public var canStartTranscription: Bool { hasAcknowledgedPrivacyNotice }
    public var isNonDefaultSTTModel: Bool { sttModelID != AppSettings.defaultSTTModelID }
    public var isNonDefaultSummaryModel: Bool { summaryModelID != AppSettings.defaultSummaryModelID }

    /// 實際送出的 language_codes（`useZhTWHint` 優先；預設 nil = 自動偵測）
    public var effectiveLanguageCodes: [String]? {
        if useZhTWHint { return ["zh-TW"] }
        if let codes = languageCodes, !codes.isEmpty { return codes }
        return nil
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion, sttModelID, summaryModelID, languageCodes, useZhTWHint, chunking, advancedAllowLongChunks, alignment,
             enableOpenCCS2TWP, customVocabulary, summaryTemplateID, customSummaryPrompt, summaryMaxInputCharacters,
             recordingPresetKind, uploadTimeoutSeconds, transcribeTimeoutSeconds, maxConcurrentChunks, confirmBeforeEachUpload,
             keepChunkFilesAfterProcessing, hasAcknowledgedPrivacyNotice, autoTranscribeAfterWatchStop, estimatedUSDPerAudioMinute,
             audioInputUSDPerMillionTokens, outputUSDPerMillionTokens
    }

    /// 缺欄位一律用預設值；未知欄位忽略
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? def }
        schemaVersion = v(.schemaVersion, d.schemaVersion)
        sttModelID = v(.sttModelID, d.sttModelID)
        summaryModelID = v(.summaryModelID, d.summaryModelID)
        languageCodes = (try? c.decodeIfPresent([String].self, forKey: .languageCodes)) ?? nil
        useZhTWHint = v(.useZhTWHint, d.useZhTWHint)
        chunking = v(.chunking, d.chunking)
        advancedAllowLongChunks = v(.advancedAllowLongChunks, d.advancedAllowLongChunks)
        alignment = v(.alignment, d.alignment)
        enableOpenCCS2TWP = v(.enableOpenCCS2TWP, d.enableOpenCCS2TWP)
        customVocabulary = v(.customVocabulary, d.customVocabulary)
        summaryTemplateID = v(.summaryTemplateID, d.summaryTemplateID)
        customSummaryPrompt = (try? c.decodeIfPresent(String.self, forKey: .customSummaryPrompt)) ?? nil
        summaryMaxInputCharacters = v(.summaryMaxInputCharacters, d.summaryMaxInputCharacters)
        recordingPresetKind = v(.recordingPresetKind, d.recordingPresetKind)
        uploadTimeoutSeconds = v(.uploadTimeoutSeconds, d.uploadTimeoutSeconds)
        transcribeTimeoutSeconds = v(.transcribeTimeoutSeconds, d.transcribeTimeoutSeconds)
        maxConcurrentChunks = v(.maxConcurrentChunks, d.maxConcurrentChunks)
        confirmBeforeEachUpload = v(.confirmBeforeEachUpload, d.confirmBeforeEachUpload)
        keepChunkFilesAfterProcessing = v(.keepChunkFilesAfterProcessing, d.keepChunkFilesAfterProcessing)
        hasAcknowledgedPrivacyNotice = v(.hasAcknowledgedPrivacyNotice, d.hasAcknowledgedPrivacyNotice)
        autoTranscribeAfterWatchStop = v(.autoTranscribeAfterWatchStop, d.autoTranscribeAfterWatchStop)
        estimatedUSDPerAudioMinute = v(.estimatedUSDPerAudioMinute, d.estimatedUSDPerAudioMinute)
        audioInputUSDPerMillionTokens = v(.audioInputUSDPerMillionTokens, d.audioInputUSDPerMillionTokens)
        outputUSDPerMillionTokens = v(.outputUSDPerMillionTokens, d.outputUSDPerMillionTokens)
    }
}

public enum SettingsIssue: Equatable, Sendable, Hashable {
    case warnLowOverlap
    case clampedChunkDuration(from: Int, to: Int)
    case clampedOverlap(from: Int, to: Int)
    case invalidModelID(field: String, reason: String)
    case forbiddenLanguageCode
    case vocabularyTruncated(dropped: Int)
    case customPromptTooLong
    case clampedValue(field: String)

    public var isError: Bool {
        switch self { case .invalidModelID, .forbiddenLanguageCode: return true; default: return false }
    }

    public var message: String {
        switch self {
        case .warnLowOverlap: return "重疊太短時可能對不到講者（建議 20–60 秒）"
        case let .clampedChunkDuration(f, t): return "每段長度 \(f) 秒已調整為 \(t) 秒"
        case let .clampedOverlap(f, t): return "重疊秒數 \(f) 已調整為 \(t)"
        case let .invalidModelID(field, reason): return "\(field) 不合法：\(reason)"
        case .forbiddenLanguageCode: return "此語言代碼會強制輸出簡體，已禁止使用"
        case let .vocabularyTruncated(d): return "詞彙超過 1,000 筆，已捨棄 \(d) 筆"
        case .customPromptTooLong: return "自訂提示詞超過 4,000 字元，已截斷"
        case let .clampedValue(field): return "\(field) 已調整到合法範圍"
        }
    }
}

public enum ModelIDValidator {
    public static func validate(_ id: String) -> String? {
        if id.isEmpty { return "不可為空" }
        if id.count > 64 { return "超過 64 字元" }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        if id.unicodeScalars.contains(where: { !allowed.contains($0) }) { return "只能包含英數字、「.」「_」「-」" }
        return nil
    }
}

public enum ChunkingValidator {
    /// C-07：先夾 D，再夾 O（硬範圍 10…120 且 ≤ floor(D/3)）；O < 20 一律回報 warnLowOverlap
    public static func validate(_ config: ChunkingConfig, allowLongChunks: Bool) -> (ChunkingConfig, [SettingsIssue]) {
        var c = config
        var issues: [SettingsIssue] = []
        let maxD = allowLongChunks ? 3600 : 900
        let d = min(max(c.chunkDurationSeconds, 120), maxD)
        if d != c.chunkDurationSeconds { issues.append(.clampedChunkDuration(from: c.chunkDurationSeconds, to: d)); c.chunkDurationSeconds = d }
        var o = min(max(c.chunkOverlapSeconds, 10), 120)
        o = min(o, d / 3)
        if o != c.chunkOverlapSeconds { issues.append(.clampedOverlap(from: c.chunkOverlapSeconds, to: o)); c.chunkOverlapSeconds = o }
        if c.chunkOverlapSeconds < 20 { issues.append(.warnLowOverlap) }
        return (c, issues)
    }
}

public enum VocabularyNormalizer {
    /// 去空白、去空項、去重（保留首次出現順序）、上限 1,000
    public static func normalize(_ words: [String], limit: Int = AppSettings.vocabularyLimit) -> (words: [String], dropped: Int) {
        var seen = Set<String>()
        var out: [String] = []
        for w in words {
            let t = w.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, !seen.contains(t) else { continue }
            seen.insert(t); out.append(t)
        }
        if out.count > limit { return (Array(out.prefix(limit)), out.count - limit) }
        return (out, 0)
    }

    public enum AddResult: Equatable, Sendable { case added, duplicate, empty, vocabularyFull }

    public static func add(_ word: String, to list: inout [String]) -> AddResult {
        let t = word.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return .empty }
        if list.contains(t) { return .duplicate }
        if list.count >= AppSettings.vocabularyLimit { return .vocabularyFull }
        list.append(t)
        return .added
    }

    /// 貼上多行：合併後去重，只收前 1,000 筆
    public static func paste(_ text: String, into list: inout [String]) -> (added: Int, dropped: Int) {
        let before = list.count
        let lines = text.components(separatedBy: .newlines)
        let (merged, dropped) = normalize(list + lines)
        list = merged
        return (list.count - before, dropped)
    }
}

public extension AppSettings {
    /// 驗證並夾值。錯誤級（模型 ID、禁用語言）→ `issues` 含 isError == true 的項目，呼叫端應拒絕儲存
    func validated() -> (AppSettings, [SettingsIssue]) {
        var s = self
        var issues: [SettingsIssue] = []
        let (c, ci) = ChunkingValidator.validate(chunking, allowLongChunks: advancedAllowLongChunks)
        s.chunking = c; issues += ci
        if let r = ModelIDValidator.validate(sttModelID) { issues.append(.invalidModelID(field: "STT 模型 ID", reason: r)) }
        if let r = ModelIDValidator.validate(summaryModelID) { issues.append(.invalidModelID(field: "摘要模型 ID", reason: r)) }
        if let codes = languageCodes, codes.contains(where: ForbiddenLanguageCodes.isForbidden) { issues.append(.forbiddenLanguageCode) }
        let (v, dropped) = VocabularyNormalizer.normalize(customVocabulary)
        s.customVocabulary = v
        if dropped > 0 { issues.append(.vocabularyTruncated(dropped: dropped)) }
        if let p = customSummaryPrompt, p.count > 4000 { s.customSummaryPrompt = String(p.prefix(4000)); issues.append(.customPromptTooLong) }
        func clamp<T: Comparable>(_ kp: WritableKeyPath<AppSettings, T>, _ lo: T, _ hi: T, _ name: String) {
            let val = s[keyPath: kp]
            let nv = min(max(val, lo), hi)
            if nv != val { s[keyPath: kp] = nv; issues.append(.clampedValue(field: name)) }
        }
        clamp(\.summaryMaxInputCharacters, 20_000, 1_000_000, "summaryMaxInputCharacters")
        clamp(\.uploadTimeoutSeconds, 10, 600, "uploadTimeoutSeconds")
        clamp(\.transcribeTimeoutSeconds, 30, 900, "transcribeTimeoutSeconds")
        clamp(\.maxConcurrentChunks, 1, 3, "maxConcurrentChunks")
        clamp(\.estimatedUSDPerAudioMinute, 0, 1, "estimatedUSDPerAudioMinute")
        clamp(\.alignment.minEvidenceSeconds, 0.5, 5, "minEvidenceSeconds")
        clamp(\.alignment.minDominance, 0.5, 1, "minDominance")
        clamp(\.alignment.gapFillSeconds, 0, 2, "gapFillSeconds")
        clamp(\.alignment.frameSeconds, 0.005, 0.05, "frameSeconds")
        clamp(\.alignment.seamSearchWindowSeconds, 0, 10, "seamSearchWindowSeconds")
        clamp(\.alignment.minPauseForSeamSeconds, 0.1, 1, "minPauseForSeamSeconds")
        return (s, issues)
    }
}

public enum CostEstimator {
    /// 6.9：分鐘 × 計費係數（計畫總秒數 / 原始秒數）× 每分鐘單價
    public static func estimate(durationSeconds: Double, plans: [ChunkPlan], usdPerMinute: Double) -> Double {
        guard durationSeconds > 0 else { return 0 }
        let billed = plans.isEmpty ? durationSeconds : plans.reduce(0) { $0 + $1.durationSeconds }
        let factor = billed / durationSeconds
        return durationSeconds / 60 * factor * usdPerMinute
    }

    /// 依回傳 usage × 牌價推算（非帳單）
    public static func fromUsage(inputTokens: Int, outputTokens: Int, inputUSDPerMillion: Double = 1.25, outputUSDPerMillion: Double = 7.50) -> Double {
        Double(inputTokens) * inputUSDPerMillion / 1_000_000 + Double(outputTokens) * outputUSDPerMillion / 1_000_000
    }

    public static let disclaimer = "估算值，依回傳 token 數乘牌價推算，非實際帳單"
}
