import Foundation
import MeetingCore

/// 主流程：只依賴 MeetingCore 的 protocol；不知道切片模組的存在
public final class TranscriptionOrchestrator: TranscriptionOrchestrating, @unchecked Sendable {
    public let segmentation: any AudioSegmentationStrategy
    public let alignment: any SpeakerAlignmentEngine
    let transcription: any TranscriptionService
    let parser: any TranscriptResponseParsing
    public let converter: any TraditionalChineseConverting
    let store: any MeetingStore
    let log: any LogSink
    let redactor: Redactor
    let assembler = TranscriptAssembler()

    public init(segmentation: any AudioSegmentationStrategy, alignment: any SpeakerAlignmentEngine, transcription: any TranscriptionService,
                parser: any TranscriptResponseParsing, converter: any TraditionalChineseConverting, store: any MeetingStore,
                log: any LogSink = NullLogSink(), redactor: Redactor = Redactor()) {
        self.segmentation = segmentation; self.alignment = alignment; self.transcription = transcription; self.parser = parser
        self.converter = converter; self.store = store; self.log = log; self.redactor = redactor
    }

    public func plan(for job: MeetingJob) -> [ChunkPlan] {
        segmentation.plan(totalDurationSeconds: job.audio.durationSeconds, config: job.chunking)
    }

    public func run(_ job: MeetingJob, progress: @escaping @Sendable (PipelineProgress) -> Void) async throws -> TranscriptDocument {
        let plans = plan(for: job)
        let tracker = ProgressTracker(plans: plans, report: progress)
        tracker.stage(.preparing)
        let existing = try await store.loadRawResponses(meetingID: job.meetingID)
        for p in plans where existing[p.index] != nil { tracker.chunk(p.index, .done) }
        let pending = plans.filter { existing[$0.index] == nil }
        var exportedFiles: [URL] = []

        if !pending.isEmpty { tracker.stage(.chunking) }
        let limit = max(1, min(job.maxConcurrentChunks, 3))
        if limit == 1 {
            for p in pending {
                let url = try await processChunk(p, job: job, tracker: tracker)
                if let url { exportedFiles.append(url) }
            }
        } else {
            try await withThrowingTaskGroup(of: URL?.self) { group in
                var iterator = pending.makeIterator()
                for _ in 0..<limit { if let p = iterator.next() { group.addTask { try await self.processChunk(p, job: job, tracker: tracker) } } }
                while let r = try await group.next() {
                    if let r { exportedFiles.append(r) }
                    if let p = iterator.next() { group.addTask { try await self.processChunk(p, job: job, tracker: tracker) } }
                }
            }
        }
        if !job.keepChunkFiles { for f in exportedFiles { try? FileManager.default.removeItem(at: f) } }
        try Task.checkCancellation()

        return try await assemble(meetingID: job.meetingID, plans: plans, durationSeconds: job.audio.durationSeconds,
                                  alignmentConfig: job.alignment, sttModelID: job.options.modelID, tracker: tracker)
    }

    /// 回傳匯出的切片檔（整檔直通時為 nil）
    func processChunk(_ plan: ChunkPlan, job: MeetingJob, tracker: ProgressTracker) async throws -> URL? {
        try Task.checkCancellation()
        tracker.chunk(plan.index, .running(.chunking))
        let file: AudioChunkFile
        do {
            file = try await segmentation.export(plan, from: job.audio, sourceURL: job.audioFileURL, to: job.chunkDirectory)
        } catch is CancellationError { throw CancellationError() }
        catch { throw fail(plan, .chunking, error, tracker) }
        let exported = file.fileURL == job.audioFileURL ? nil : file.fileURL
        tracker.stage(.uploading)
        tracker.chunk(plan.index, .running(.transcribing))
        do {
            let raw = try await transcription.transcribe(AudioChunkInput(fileURL: file.fileURL, format: file.uploadFormat, chunkIndex: plan.index), options: job.options)
            try await store.saveRawResponse(raw.body, meetingID: job.meetingID, chunkIndex: plan.index)
            log.log(LogEntry(event: "chunk-done", chunkIndex: plan.index, tokens: raw.usage?.totalTokens))
            tracker.stage(.transcribing)
            tracker.chunk(plan.index, .done)
        } catch is CancellationError {
            tracker.chunk(plan.index, .failed("已取消"))
            throw CancellationError()
        } catch {
            if !job.keepChunkFiles, let exported { try? FileManager.default.removeItem(at: exported) }
            throw fail(plan, .transcribing, error, tracker)
        }
        return exported
    }

    func fail(_ plan: ChunkPlan, _ stage: PipelineStage, _ error: Error, _ tracker: ProgressTracker) -> PipelineError {
        let message = redactor.redact((error as? LocalizedError)?.errorDescription ?? String(describing: error))
        tracker.chunk(plan.index, .failed(message))
        log.log(LogEntry(event: "chunk-failed", chunkIndex: plan.index))
        return PipelineError.chunkFailed(stage: stage, chunkIndex: plan.index, message: message)
    }

    /// 用已存的 raw 重跑 parse＋stitch＋繁轉（不打 API）
    public func reassemble(meetingID: UUID, plans: [ChunkPlan], durationSeconds: Double, alignmentConfig: AlignmentConfig, sttModelID: String) async throws -> TranscriptDocument {
        try await assemble(meetingID: meetingID, plans: plans, durationSeconds: durationSeconds, alignmentConfig: alignmentConfig,
                           sttModelID: sttModelID, tracker: ProgressTracker(plans: plans, report: { _ in }))
    }

    func assemble(meetingID: UUID, plans: [ChunkPlan], durationSeconds: Double, alignmentConfig: AlignmentConfig, sttModelID: String, tracker: ProgressTracker) async throws -> TranscriptDocument {
        tracker.stage(.parsing)
        let raws = try await store.loadRawResponses(meetingID: meetingID)
        var parsed: [ParsedChunkTranscript] = []
        var parseWarnings: [TranscriptWarning] = []
        for p in plans.sorted(by: { $0.index < $1.index }) {
            guard let data = raws[p.index] else {
                throw PipelineError.chunkFailed(stage: .parsing, chunkIndex: p.index, message: "缺少轉錄結果")
            }
            do {
                let c = try parser.parse(data, chunkOffset: p.startSeconds, chunkIndex: p.index)
                parsed.append(c); parseWarnings += c.warnings
            } catch {
                throw PipelineError.chunkFailed(stage: .parsing, chunkIndex: p.index, message: "回應無法解析（\(error)）")
            }
        }
        tracker.stage(.stitching)
        let stitch = alignment.stitch(chunks: parsed, plans: plans, config: alignmentConfig)
        tracker.stage(.converting)
        var uniqueWarnings: [TranscriptWarning] = []
        for w in parseWarnings where !uniqueWarnings.contains(w) { uniqueWarnings.append(w) }
        return assembler.makeDocument(stitch: stitch, durationSeconds: durationSeconds, converter: converter, sttModelID: sttModelID, parseWarnings: uniqueWarnings)
    }

    /// 由已存 raw 加總 usage
    public func usage(meetingID: UUID) async -> UsageSummary? {
        guard let raws = try? await store.loadRawResponses(meetingID: meetingID), !raws.isEmpty else { return nil }
        var total: UsageSummary? = nil
        for (i, d) in raws {
            guard let u = (try? parser.parse(d, chunkOffset: 0, chunkIndex: i))?.usage else { continue }
            total = total.map { $0 + u } ?? u
        }
        return total
    }
}

final class ProgressTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var progress: PipelineProgress
    private let report: @Sendable (PipelineProgress) -> Void

    init(plans: [ChunkPlan], report: @escaping @Sendable (PipelineProgress) -> Void) {
        progress = PipelineProgress(stage: .queued, chunkPlans: plans, chunkStates: Dictionary(uniqueKeysWithValues: plans.map { ($0.index, .pending) }))
        self.report = report
    }

    func stage(_ s: PipelineStage) { lock.lock(); progress.stage = s; let p = progress; lock.unlock(); report(p) }
    func chunk(_ i: Int, _ s: ChunkState) { lock.lock(); progress.chunkStates[i] = s; let p = progress; lock.unlock(); report(p) }
}
