import Foundation

public enum AudioSource: String, Codable, Equatable, Sendable { case recorded, imported }

public struct AudioAsset: Codable, Equatable, Sendable {
    public var id: UUID
    public var relativePath: String
    public var originalFilename: String
    public var container: String
    public var durationSeconds: Double
    public var byteCount: Int64
    public var sampleRate: Double?
    public var channels: Int?
    public var source: AudioSource

    public init(id: UUID = UUID(), relativePath: String, originalFilename: String, container: String,
                durationSeconds: Double, byteCount: Int64, sampleRate: Double? = nil, channels: Int? = nil,
                source: AudioSource) {
        self.id = id; self.relativePath = relativePath; self.originalFilename = originalFilename
        self.container = container; self.durationSeconds = durationSeconds; self.byteCount = byteCount
        self.sampleRate = sampleRate; self.channels = channels; self.source = source
    }
}

public enum PipelineStage: String, Codable, Equatable, Sendable, CaseIterable {
    case queued, preparing, chunking, uploading, transcribing, parsing, stitching, converting, summarizing, completed

    public var displayName: String {
        switch self {
        case .queued: return "排隊中"
        case .preparing: return "準備"
        case .chunking: return "切片"
        case .uploading: return "上傳"
        case .transcribing: return "轉錄"
        case .parsing: return "解析"
        case .stitching: return "講者合併"
        case .converting: return "繁體轉換"
        case .summarizing: return "產生摘要"
        case .completed: return "完成"
        }
    }
}

public enum MeetingStatus: Codable, Equatable, Sendable {
    case recorded
    case processing(PipelineStage)
    case completed
    case failed(PipelineStage, String)
    case cancelled

    public var label: String {
        switch self {
        case .recorded: return "已錄音"
        case .processing: return "處理中"
        case .completed: return "已完成"
        case .failed: return "失敗"
        case .cancelled: return "已取消"
        }
    }
}

public struct ProcessingSnapshot: Codable, Equatable, Sendable {
    public var sttModelID: String
    public var summaryModelID: String
    public var chunking: ChunkingConfig
    public var alignment: AlignmentConfig
    public var enableOpenCCS2TWP: Bool
    public var chunkPlans: [ChunkPlan]
    public var completedChunkIndices: [Int]

    public init(sttModelID: String = AppSettings.defaultSTTModelID,
                summaryModelID: String = AppSettings.defaultSummaryModelID,
                chunking: ChunkingConfig = ChunkingConfig(), alignment: AlignmentConfig = AlignmentConfig(),
                enableOpenCCS2TWP: Bool = true, chunkPlans: [ChunkPlan] = [], completedChunkIndices: [Int] = []) {
        self.sttModelID = sttModelID; self.summaryModelID = summaryModelID; self.chunking = chunking
        self.alignment = alignment; self.enableOpenCCS2TWP = enableOpenCCS2TWP; self.chunkPlans = chunkPlans
        self.completedChunkIndices = completedChunkIndices
    }
}

public struct UsageSummary: Codable, Equatable, Sendable {
    public var audioInputTokens: Int
    public var totalInputTokens: Int
    public var totalOutputTokens: Int
    public var totalTokens: Int

    public init(audioInputTokens: Int, totalInputTokens: Int, totalOutputTokens: Int, totalTokens: Int) {
        self.audioInputTokens = audioInputTokens; self.totalInputTokens = totalInputTokens
        self.totalOutputTokens = totalOutputTokens; self.totalTokens = totalTokens
    }

    public static func + (l: UsageSummary, r: UsageSummary) -> UsageSummary {
        UsageSummary(audioInputTokens: l.audioInputTokens + r.audioInputTokens,
                     totalInputTokens: l.totalInputTokens + r.totalInputTokens,
                     totalOutputTokens: l.totalOutputTokens + r.totalOutputTokens,
                     totalTokens: l.totalTokens + r.totalTokens)
    }
}

public struct MeetingRecord: Codable, Identifiable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public var id: UUID
    public var schemaVersion: Int
    public var title: String
    public var createdAt: Date
    public var audio: AudioAsset
    public var status: MeetingStatus
    public var extraVocabulary: [String]
    public var processing: ProcessingSnapshot
    public var usage: UsageSummary?
    public var estimatedCostUSD: Double?

    public init(id: UUID = UUID(), schemaVersion: Int = MeetingRecord.currentSchemaVersion, title: String? = nil,
                createdAt: Date = Date(), audio: AudioAsset, status: MeetingStatus = .recorded,
                extraVocabulary: [String] = [], processing: ProcessingSnapshot = ProcessingSnapshot(),
                usage: UsageSummary? = nil, estimatedCostUSD: Double? = nil) {
        self.id = id; self.schemaVersion = schemaVersion
        self.title = title ?? MeetingRecord.defaultTitle(for: createdAt)
        self.createdAt = createdAt; self.audio = audio; self.status = status
        self.extraVocabulary = extraVocabulary; self.processing = processing; self.usage = usage
        self.estimatedCostUSD = estimatedCostUSD
    }

    public static func defaultTitle(for date: Date) -> String {
        "會議 " + TaipeiDateFormatting.string(date, format: "yyyy-MM-dd HH:mm")
    }
}

public enum TaipeiDateFormatting {
    public static let timeZone = TimeZone(identifier: "Asia/Taipei")!
    public static func string(_ date: Date, format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = timeZone
        f.dateFormat = format
        return f.string(from: date)
    }
}

public enum ReviewReason: String, Codable, Equatable, Sendable {
    case noOverlapEvidence, lowDominance, lowCoverage, ambiguousMatch, chunkingModuleUnavailable
}

public struct WordTiming: Codable, Equatable, Sendable {
    public var text: String
    public var startSeconds: Double?
    public var endSeconds: Double?
    public var localSpeaker: String?
    public var globalSpeakerID: String?
    public var languageCode: String?
    public var leadingSeparator: String
    public var chunkIndex: Int

    public init(text: String, startSeconds: Double?, endSeconds: Double?, localSpeaker: String? = nil,
                globalSpeakerID: String? = nil, languageCode: String? = nil, leadingSeparator: String = "",
                chunkIndex: Int = 0) {
        self.text = text; self.startSeconds = startSeconds; self.endSeconds = endSeconds
        self.localSpeaker = localSpeaker; self.globalSpeakerID = globalSpeakerID; self.languageCode = languageCode
        self.leadingSeparator = leadingSeparator; self.chunkIndex = chunkIndex
    }
}

public struct SpeakerProfile: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var displayName: String?
    public var colorIndex: Int
    public var mergedInto: String?
    public var needsReview: Bool
    public var reviewReasons: [ReviewReason]
    public var suggestedMergeTargetID: String?

    public init(id: String, displayName: String? = nil, colorIndex: Int = 0, mergedInto: String? = nil,
                needsReview: Bool = false, reviewReasons: [ReviewReason] = [], suggestedMergeTargetID: String? = nil) {
        self.id = id; self.displayName = displayName; self.colorIndex = colorIndex; self.mergedInto = mergedInto
        self.needsReview = needsReview; self.reviewReasons = reviewReasons; self.suggestedMergeTargetID = suggestedMergeTargetID
    }

    /// "G3" → 3
    public var ordinal: Int? { GlobalSpeakerID.ordinal(of: id) }
    public var defaultDisplayName: String { "講者 \((ordinal ?? 0) + 1)" }
    public var resolvedDisplayName: String { displayName?.isEmpty == false ? displayName! : defaultDisplayName }
}

public enum GlobalSpeakerID {
    public static func make(_ n: Int) -> String { "G\(n)" }
    public static func ordinal(of id: String) -> Int? {
        guard id.hasPrefix("G") else { return nil }
        return Int(id.dropFirst())
    }
}

public struct TranscriptSegment: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var speakerID: String
    public var startSeconds: Double
    public var endSeconds: Double
    public var rawText: String
    public var text: String
    public var wordRange: Range<Int>?
    public var isEdited: Bool
    public var needsReview: Bool

    public init(id: UUID = UUID(), speakerID: String, startSeconds: Double, endSeconds: Double, rawText: String,
                text: String, wordRange: Range<Int>? = nil, isEdited: Bool = false, needsReview: Bool = false) {
        self.id = id; self.speakerID = speakerID; self.startSeconds = startSeconds; self.endSeconds = endSeconds
        self.rawText = rawText; self.text = text; self.wordRange = wordRange; self.isEdited = isEdited
        self.needsReview = needsReview
    }
}

public enum ChunkAlignmentStatus: String, Codable, Equatable, Sendable { case ok, needsReview }

public struct ChunkReport: Codable, Equatable, Sendable {
    public var chunkIndex: Int
    public var startSeconds: Double
    public var endSeconds: Double
    public var localToGlobal: [String: String]
    public var evidenceSeconds: [String: Double]
    public var coverage: Double?
    public var status: ChunkAlignmentStatus
    public var reasons: [ReviewReason]

    public init(chunkIndex: Int, startSeconds: Double, endSeconds: Double, localToGlobal: [String: String],
                evidenceSeconds: [String: Double] = [:], coverage: Double? = nil, status: ChunkAlignmentStatus = .ok,
                reasons: [ReviewReason] = []) {
        self.chunkIndex = chunkIndex; self.startSeconds = startSeconds; self.endSeconds = endSeconds
        self.localToGlobal = localToGlobal; self.evidenceSeconds = evidenceSeconds; self.coverage = coverage
        self.status = status; self.reasons = reasons
    }
}

public enum TranscriptWarning: Codable, Equatable, Sendable, Hashable {
    case malformedTimestamp
    case nonMonotonicTimestamp
    case indexTextMismatch
    case invalidByteOffset
    case emptyTranscript
    case ignoredAnnotationType
    case unexpectedSpeakerFormat
    case partialSpeakerMissing
    case chunkBoundaryUnaligned(chunkIndex: Int)
    case overlapTextMismatch(chunkIndex: Int)
    case seamTimeOverlap(chunkIndex: Int)
    case speakerCountHigh(count: Int)
    case chunkingModuleUnavailable
    case conversionDegraded

    public var kind: String {
        switch self {
        case .malformedTimestamp: return "malformedTimestamp"
        case .nonMonotonicTimestamp: return "nonMonotonicTimestamp"
        case .indexTextMismatch: return "indexTextMismatch"
        case .invalidByteOffset: return "invalidByteOffset"
        case .emptyTranscript: return "emptyTranscript"
        case .ignoredAnnotationType: return "ignoredAnnotationType"
        case .unexpectedSpeakerFormat: return "unexpectedSpeakerFormat"
        case .partialSpeakerMissing: return "partialSpeakerMissing"
        case .chunkBoundaryUnaligned: return "chunkBoundaryUnaligned"
        case .overlapTextMismatch: return "overlapTextMismatch"
        case .seamTimeOverlap: return "seamTimeOverlap"
        case .speakerCountHigh: return "speakerCountHigh"
        case .chunkingModuleUnavailable: return "chunkingModuleUnavailable"
        case .conversionDegraded: return "conversionDegraded"
        }
    }
}

public struct TranscriptDocument: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public var schemaVersion: Int
    public var durationSeconds: Double
    public var words: [WordTiming]
    public var speakers: [SpeakerProfile]
    public var segments: [TranscriptSegment]
    public var chunkReports: [ChunkReport]
    public var warnings: [TranscriptWarning]
    public var conversion: String
    public var sttModelID: String
    public var generatedAt: Date

    public init(schemaVersion: Int = TranscriptDocument.currentSchemaVersion, durationSeconds: Double,
                words: [WordTiming], speakers: [SpeakerProfile], segments: [TranscriptSegment],
                chunkReports: [ChunkReport], warnings: [TranscriptWarning], conversion: String,
                sttModelID: String, generatedAt: Date) {
        self.schemaVersion = schemaVersion; self.durationSeconds = durationSeconds; self.words = words
        self.speakers = speakers; self.segments = segments; self.chunkReports = chunkReports
        self.warnings = warnings; self.conversion = conversion; self.sttModelID = sttModelID
        self.generatedAt = generatedAt
    }

    public var isConversionDegraded: Bool { conversion == ConverterIdentifier.degraded }
    public var speakersNeedingReview: [SpeakerProfile] { speakers.filter { $0.needsReview && $0.mergedInto == nil } }

    /// 依 `mergedInto` 解析到最終講者（防循環）
    public func resolvedSpeakerID(_ id: String) -> String {
        var current = id
        var seen: Set<String> = [current]
        while let next = speakers.first(where: { $0.id == current })?.mergedInto, !seen.contains(next) {
            seen.insert(next); current = next
        }
        return current
    }

    public func speaker(_ id: String) -> SpeakerProfile? { speakers.first { $0.id == resolvedSpeakerID(id) } }
    public func displayName(forSpeaker id: String) -> String {
        speaker(id)?.resolvedDisplayName ?? SpeakerProfile(id: id).defaultDisplayName
    }

    /// 段落是否需要確認：依「解析後講者」的 needsReview
    public func segmentNeedsReview(_ segment: TranscriptSegment) -> Bool {
        let original = speakers.first { $0.id == segment.speakerID }
        if original?.mergedInto != nil { return false }
        return original?.needsReview ?? false
    }

    public mutating func merge(speaker source: String, into target: String) {
        guard source != target, let i = speakers.firstIndex(where: { $0.id == source }) else { return }
        speakers[i].mergedInto = target
        refreshSegmentReviewFlags()
    }

    public mutating func unmerge(speaker source: String) {
        guard let i = speakers.firstIndex(where: { $0.id == source }) else { return }
        speakers[i].mergedInto = nil
        refreshSegmentReviewFlags()
    }

    public mutating func keepIndependent(speaker id: String) {
        guard let i = speakers.firstIndex(where: { $0.id == id }) else { return }
        speakers[i].needsReview = false
        speakers[i].suggestedMergeTargetID = nil
        refreshSegmentReviewFlags()
    }

    public mutating func rename(speaker id: String, to name: String?) {
        let target = resolvedSpeakerID(id)
        guard let i = speakers.firstIndex(where: { $0.id == target }) else { return }
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        speakers[i].displayName = (trimmed?.isEmpty ?? true) ? nil : trimmed
    }

    public mutating func refreshSegmentReviewFlags() {
        for i in segments.indices { segments[i].needsReview = segmentNeedsReview(segments[i]) }
    }
}

public struct ActionItem: Codable, Equatable, Sendable {
    public var task: String
    public var owner: String?
    public var due: String?
    public init(task: String, owner: String? = nil, due: String? = nil) { self.task = task; self.owner = owner; self.due = due }
}

public struct MeetingSummary: Codable, Equatable, Sendable {
    public var title: String
    public var overview: String
    public var keyPoints: [String]
    public var decisions: [String]
    public var actionItems: [ActionItem]
    public var openQuestions: [String]
    public var modelID: String
    public var templateID: String
    public var generatedAt: Date
    public var isUserEdited: Bool
    /// 額外欄位（DECISIONS DC-D07）：結構化解析失敗時保留原文
    public var isUnstructured: Bool

    public init(title: String, overview: String, keyPoints: [String] = [], decisions: [String] = [],
                actionItems: [ActionItem] = [], openQuestions: [String] = [], modelID: String, templateID: String,
                generatedAt: Date, isUserEdited: Bool = false, isUnstructured: Bool = false) {
        self.title = title; self.overview = overview; self.keyPoints = keyPoints; self.decisions = decisions
        self.actionItems = actionItems; self.openQuestions = openQuestions; self.modelID = modelID
        self.templateID = templateID; self.generatedAt = generatedAt; self.isUserEdited = isUserEdited
        self.isUnstructured = isUnstructured
    }

    enum CodingKeys: String, CodingKey {
        case title, overview, keyPoints, decisions, actionItems, openQuestions, modelID, templateID, generatedAt, isUserEdited, isUnstructured
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decode(String.self, forKey: .title)
        overview = try c.decode(String.self, forKey: .overview)
        keyPoints = try c.decodeIfPresent([String].self, forKey: .keyPoints) ?? []
        decisions = try c.decodeIfPresent([String].self, forKey: .decisions) ?? []
        actionItems = try c.decodeIfPresent([ActionItem].self, forKey: .actionItems) ?? []
        openQuestions = try c.decodeIfPresent([String].self, forKey: .openQuestions) ?? []
        modelID = try c.decode(String.self, forKey: .modelID)
        templateID = try c.decode(String.self, forKey: .templateID)
        generatedAt = try c.decode(Date.self, forKey: .generatedAt)
        isUserEdited = try c.decodeIfPresent(Bool.self, forKey: .isUserEdited) ?? false
        isUnstructured = try c.decodeIfPresent(Bool.self, forKey: .isUnstructured) ?? false
    }

    /// 8.5：所有使用者可見字串欄位過一次繁轉；modelID／templateID 不轉
    public func converted(using converter: any TraditionalChineseConverting) -> MeetingSummary {
        var s = self
        s.title = converter.convert(title)
        s.overview = converter.convert(overview)
        s.keyPoints = keyPoints.map(converter.convert)
        s.decisions = decisions.map(converter.convert)
        s.openQuestions = openQuestions.map(converter.convert)
        s.actionItems = actionItems.map { ActionItem(task: converter.convert($0.task), owner: $0.owner.map(converter.convert), due: $0.due.map(converter.convert)) }
        return s
    }
}

public struct MeetingBundle: Equatable, Sendable {
    public var record: MeetingRecord
    public var transcript: TranscriptDocument?
    public var summary: MeetingSummary?
    /// 檔案 schemaVersion 比 App 新 → 唯讀
    public var isReadOnly: Bool

    public init(record: MeetingRecord, transcript: TranscriptDocument? = nil, summary: MeetingSummary? = nil, isReadOnly: Bool = false) {
        self.record = record; self.transcript = transcript; self.summary = summary; self.isReadOnly = isReadOnly
    }
}

public struct ParsedChunkTranscript: Equatable, Sendable {
    public var chunkIndex: Int
    public var chunkOffset: Double
    public var text: String
    public var words: [WordTiming]
    public var warnings: [TranscriptWarning]
    public var usage: UsageSummary?

    public init(chunkIndex: Int, chunkOffset: Double, text: String = "", words: [WordTiming], warnings: [TranscriptWarning] = [], usage: UsageSummary? = nil) {
        self.chunkIndex = chunkIndex; self.chunkOffset = chunkOffset; self.text = text; self.words = words
        self.warnings = warnings; self.usage = usage
    }

    /// 本 chunk 出現過的本地講者標籤（依首次出現順序）
    public var localSpeakerLabels: [String] {
        var seen: [String] = []
        for w in words { let l = w.localSpeaker ?? SpeakerLabel.none; if !seen.contains(l) { seen.append(l) } }
        return seen
    }
}

public enum SpeakerLabel {
    /// 單講者（API 沒給 speaker 欄位）
    public static let none = "∅"
    /// "spk:3" → 3
    public static func number(_ label: String) -> Int? {
        guard label.hasPrefix("spk:") else { return nil }
        return Int(label.dropFirst(4))
    }
}
