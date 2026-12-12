import Foundation

// ── 設定（全部來自 SettingsStore，可在設定頁調整）──
public struct ChunkingConfig: Codable, Equatable, Sendable {
    public var enableChunking: Bool = true
    public var chunkDurationSeconds: Int = 900
    public var chunkOverlapSeconds: Int = 30

    public init(enableChunking: Bool = true, chunkDurationSeconds: Int = 900, chunkOverlapSeconds: Int = 30) {
        self.enableChunking = enableChunking; self.chunkDurationSeconds = chunkDurationSeconds
        self.chunkOverlapSeconds = chunkOverlapSeconds
    }
}

public struct ChunkPlan: Codable, Equatable, Sendable {
    public let index: Int
    public let startSeconds: Double
    public let endSeconds: Double
    public var durationSeconds: Double { endSeconds - startSeconds }
    public let isWholeFile: Bool

    public init(index: Int, startSeconds: Double, endSeconds: Double, isWholeFile: Bool) {
        self.index = index; self.startSeconds = startSeconds; self.endSeconds = endSeconds; self.isWholeFile = isWholeFile
    }

    public var label: String {
        "第 \(index + 1) 段 \(TimeFormatting.clock(startSeconds))–\(TimeFormatting.clock(endSeconds))"
    }
}

public enum UploadAudioFormat: Equatable, Sendable {
    case m4a, wav, aacADTS, transcodedToM4A(original: String)

    public var mimeType: String {
        switch self {
        case .m4a, .transcodedToM4A: return "audio/m4a"
        case .wav: return "audio/wav"
        case .aacADTS: return "audio/aac"
        }
    }
}

public struct AudioChunkFile: Sendable {
    public let plan: ChunkPlan
    public let fileURL: URL
    public let uploadFormat: UploadAudioFormat
    public init(plan: ChunkPlan, fileURL: URL, uploadFormat: UploadAudioFormat) {
        self.plan = plan; self.fileURL = fileURL; self.uploadFormat = uploadFormat
    }
}

public protocol AudioSegmentationStrategy: Sendable {
    func plan(totalDurationSeconds: Double, config: ChunkingConfig) -> [ChunkPlan]
    func export(_ plan: ChunkPlan, from source: AudioAsset, sourceURL: URL, to directory: URL) async throws -> AudioChunkFile
}

public struct AlignmentConfig: Codable, Equatable, Sendable {
    public var minEvidenceSeconds: Double = 1.0
    public var minDominance: Double = 0.8
    public var gapFillSeconds: Double = 0.6
    public var frameSeconds: Double = 0.01
    public var seamSearchWindowSeconds: Double = 5
    public var minPauseForSeamSeconds: Double = 0.3
    public init() {}
}

public protocol SpeakerAlignmentEngine: Sendable {
    func stitch(chunks: [ParsedChunkTranscript], plans: [ChunkPlan], config: AlignmentConfig) -> StitchResult
}

public struct StitchResult: Sendable {
    public var words: [WordTiming]
    public var speakers: [SpeakerProfile]
    public var chunkReports: [ChunkReport]
    public var warnings: [TranscriptWarning]
    public init(words: [WordTiming], speakers: [SpeakerProfile], chunkReports: [ChunkReport], warnings: [TranscriptWarning]) {
        self.words = words; self.speakers = speakers; self.chunkReports = chunkReports; self.warnings = warnings
    }
}

// MARK: - 直通實作（不屬於可移除模組）

public struct PassthroughSegmentationStrategy: AudioSegmentationStrategy {
    public init() {}
    public func plan(totalDurationSeconds: Double, config: ChunkingConfig) -> [ChunkPlan] {
        [ChunkPlan(index: 0, startSeconds: 0, endSeconds: totalDurationSeconds, isWholeFile: true)]
    }
    public func export(_ plan: ChunkPlan, from source: AudioAsset, sourceURL: URL, to directory: URL) async throws -> AudioChunkFile {
        AudioChunkFile(plan: plan, fileURL: sourceURL, uploadFormat: UploadMIMEDecision.format(forContainer: source.container))
    }
}

/// 依容器決定上傳格式（6.7）：m4a／mp4 → m4a、wav → wav、aac → aacADTS、其他 → 需先轉 m4a
public enum UploadMIMEDecision {
    public static func format(forContainer container: String) -> UploadAudioFormat {
        switch container.lowercased() {
        case "m4a", "mp4": return .m4a
        case "wav": return .wav
        case "aac": return .aacADTS
        default: return .transcodedToM4A(original: container.lowercased())
        }
    }
    public static func requiresTranscode(container: String) -> Bool {
        if case .transcodedToM4A = format(forContainer: container) { return true }
        return false
    }
}

/// 把一個 chunk 的本地標籤對應到全域 ID：`spk:N → G{N}`、`∅ → G0`、其他格式 → 下一個可用編號
public enum LocalLabelMapper {
    public static func initialMapping(labels: [String], startingNext: inout Int) -> [String: String] {
        var map: [String: String] = [:]
        var used = Set<Int>()
        for l in labels {
            if l == SpeakerLabel.none { map[l] = GlobalSpeakerID.make(0); used.insert(0) }
            else if let n = SpeakerLabel.number(l) { map[l] = GlobalSpeakerID.make(n); used.insert(n) }
        }
        var next = max(startingNext, (used.max() ?? -1) + 1)
        for l in labels where map[l] == nil {
            while used.contains(next) { next += 1 }
            map[l] = GlobalSpeakerID.make(next); used.insert(next); next += 1
        }
        startingNext = max(next, (used.max() ?? -1) + 1)
        return map
    }
}

public struct SingleChunkAlignmentEngine: SpeakerAlignmentEngine {
    public init() {}

    public func stitch(chunks: [ParsedChunkTranscript], plans: [ChunkPlan], config: AlignmentConfig) -> StitchResult {
        let sorted = chunks.sorted { $0.chunkIndex < $1.chunkIndex }
        var warnings: [TranscriptWarning] = []
        let multi = sorted.count > 1
        if multi { warnings.append(.chunkingModuleUnavailable) }
        var next = 0
        var words: [WordTiming] = []
        var order: [String] = []
        var reports: [ChunkReport] = []
        for chunk in sorted {
            let labels = chunk.localSpeakerLabels
            let map: [String: String]
            if multi {
                var m: [String: String] = [:]
                for l in labels { m[l] = GlobalSpeakerID.make(next); next += 1 }
                map = m
            } else {
                map = LocalLabelMapper.initialMapping(labels: labels, startingNext: &next)
            }
            for var w in chunk.words {
                let g = map[w.localSpeaker ?? SpeakerLabel.none]!
                w.globalSpeakerID = g
                if !order.contains(g) { order.append(g) }
                words.append(w)
            }
            let plan = plans.first { $0.index == chunk.chunkIndex }
            reports.append(ChunkReport(chunkIndex: chunk.chunkIndex, startSeconds: plan?.startSeconds ?? chunk.chunkOffset,
                                       endSeconds: plan?.endSeconds ?? (chunk.words.last?.endSeconds ?? chunk.chunkOffset),
                                       localToGlobal: map, coverage: nil,
                                       status: multi ? .needsReview : .ok,
                                       reasons: multi ? [.chunkingModuleUnavailable] : []))
        }
        let speakers = order.map { id in
            SpeakerProfile(id: id, colorIndex: GlobalSpeakerID.ordinal(of: id) ?? 0, needsReview: multi,
                           reviewReasons: multi ? [.chunkingModuleUnavailable] : [])
        }
        if speakers.count > 8 { warnings.append(.speakerCountHigh(count: speakers.count)) }
        return StitchResult(words: words, speakers: speakers, chunkReports: reports, warnings: warnings)
    }
}

public enum TimeFormatting {
    /// mm:ss；超過 1 小時 h:mm:ss
    public static func clock(_ seconds: Double) -> String {
        let t = max(0, Int(seconds.rounded(.down)))
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
    /// hh:mm:ss
    public static func hms(_ seconds: Double) -> String {
        let t = max(0, Int(seconds.rounded(.down)))
        return String(format: "%02d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
    }
}
