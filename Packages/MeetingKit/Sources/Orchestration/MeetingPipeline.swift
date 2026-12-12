import Foundation
import MeetingCore

/// 串起「轉錄 → 摘要 → 保存」；三種動作（重新轉錄／重新組裝／重新摘要）彼此獨立
public struct MeetingPipeline: Sendable {
    public let store: any MeetingStore
    public let orchestrator: TranscriptionOrchestrator
    let summarizer: any MeetingSummarizing
    let keyProvider: any APIKeyProviding
    let clock: any Clock

    public init(store: any MeetingStore, orchestrator: TranscriptionOrchestrator, summarizer: any MeetingSummarizing,
                keyProvider: any APIKeyProviding, clock: any Clock = SystemClock()) {
        self.store = store; self.orchestrator = orchestrator; self.summarizer = summarizer; self.keyProvider = keyProvider; self.clock = clock
    }

    public static func transcriptionOptions(settings: AppSettings, extraVocabulary: [String]) -> TranscriptionOptions {
        TranscriptionOptions(modelID: settings.sttModelID, customVocabulary: VocabularyNormalizer.normalize(settings.customVocabulary + extraVocabulary).words,
                             languageCodes: settings.effectiveLanguageCodes, store: false,
                             uploadTimeoutSeconds: Double(settings.uploadTimeoutSeconds), transcribeTimeoutSeconds: Double(settings.transcribeTimeoutSeconds))
    }

    public func makeJob(record: MeetingRecord, settings: AppSettings) -> MeetingJob {
        let dir = store.meetingDirectory(id: record.id)
        return MeetingJob(meetingID: record.id, audio: record.audio, audioFileURL: dir.appendingPathComponent(record.audio.relativePath),
                          chunkDirectory: dir.appendingPathComponent("chunks"),
                          options: Self.transcriptionOptions(settings: settings, extraVocabulary: record.extraVocabulary),
                          chunking: settings.chunking, alignment: settings.alignment, maxConcurrentChunks: settings.maxConcurrentChunks,
                          keepChunkFiles: settings.keepChunkFilesAfterProcessing)
    }

    /// 預估費用（6.9，估算）
    public func estimateCost(record: MeetingRecord, settings: AppSettings) -> (cost: Double, chunks: Int) {
        let plans = orchestrator.segmentation.plan(totalDurationSeconds: record.audio.durationSeconds, config: settings.chunking)
        return (CostEstimator.estimate(durationSeconds: record.audio.durationSeconds, plans: plans, usdPerMinute: settings.estimatedUSDPerAudioMinute), plans.count)
    }

    @discardableResult
    public func process(meetingID: UUID, settings: AppSettings, progress: @escaping @Sendable (PipelineProgress) -> Void = { _ in }) async throws -> MeetingBundle {
        guard settings.canStartTranscription else { throw PipelineError.privacyNotAcknowledged }
        guard let key = try keyProvider.currentAPIKey(), !key.isEmpty else { throw PipelineError.noAPIKey }
        var bundle = try await store.load(id: meetingID)
        guard !bundle.isReadOnly else { throw PipelineError.readOnly }
        let job = makeJob(record: bundle.record, settings: settings)
        let plans = orchestrator.plan(for: job)
        bundle.record.processing = ProcessingSnapshot(sttModelID: settings.sttModelID, summaryModelID: settings.summaryModelID,
                                                      chunking: settings.chunking, alignment: settings.alignment,
                                                      enableOpenCCS2TWP: settings.enableOpenCCS2TWP, chunkPlans: plans)
        bundle.record.estimatedCostUSD = CostEstimator.estimate(durationSeconds: job.audio.durationSeconds, plans: plans, usdPerMinute: settings.estimatedUSDPerAudioMinute)
        bundle.record.status = .processing(.preparing)
        try await store.saveRecord(bundle.record)

        let transcript: TranscriptDocument
        do {
            transcript = try await orchestrator.run(job, progress: progress)
        } catch {
            bundle.record.status = Self.status(for: error)
            bundle.record.processing.completedChunkIndices = Array((try? await store.loadRawResponses(meetingID: meetingID))?.keys ?? [:].keys).sorted()
            try? await store.saveRecord(bundle.record)
            throw error
        }
        bundle.transcript = transcript
        bundle.record.processing.completedChunkIndices = plans.map(\.index)
        if let usage = await orchestrator.usage(meetingID: meetingID) {
            bundle.record.usage = usage
            bundle.record.estimatedCostUSD = CostEstimator.fromUsage(inputTokens: usage.totalInputTokens, outputTokens: usage.totalOutputTokens,
                                                                     inputUSDPerMillion: settings.audioInputUSDPerMillionTokens,
                                                                     outputUSDPerMillion: settings.outputUSDPerMillionTokens)
        }
        bundle.record.status = .processing(.summarizing)
        try await store.saveTranscript(transcript, meetingID: meetingID)
        try await store.saveRecord(bundle.record)
        progress(PipelineProgress(stage: .summarizing, chunkPlans: plans, chunkStates: Dictionary(uniqueKeysWithValues: plans.map { ($0.index, .done) })))

        do {
            bundle.summary = try await summarize(record: bundle.record, transcript: transcript, settings: settings)
            try await store.saveSummary(bundle.summary!, meetingID: meetingID)
            bundle.record.status = .completed
        } catch is CancellationError {
            bundle.record.status = .cancelled
        } catch {
            bundle.record.status = .failed(.summarizing, Redactor().redact((error as? LocalizedError)?.errorDescription ?? "\(error)"))
        }
        try await store.saveRecord(bundle.record)
        progress(PipelineProgress(stage: .completed, chunkPlans: plans))
        return bundle
    }

    static func status(for error: Error) -> MeetingStatus {
        if error is CancellationError { return .cancelled }
        if case let PipelineError.chunkFailed(stage, idx, message) = error { return .failed(stage, "第 \(idx + 1) 段：\(message)") }
        return .failed(.preparing, Redactor().redact((error as? LocalizedError)?.errorDescription ?? "\(error)"))
    }

    func summarize(record: MeetingRecord, transcript: TranscriptDocument, settings: AppSettings) async throws -> MeetingSummary {
        let req = SummaryRequest(meetingTitle: record.title, meetingDate: record.createdAt, transcript: transcript,
                                 templateID: settings.summaryTemplateID, customPrompt: settings.customSummaryPrompt,
                                 modelID: settings.summaryModelID,
                                 vocabulary: VocabularyNormalizer.normalize(settings.customVocabulary + record.extraVocabulary).words,
                                 maxInputCharacters: settings.summaryMaxInputCharacters)
        let s = try await summarizer.summarize(req)
        return settings.enableOpenCCS2TWP ? s.converted(using: orchestrator.converter) : s
    }

    /// 重新轉錄（重打 API）：清除 raw 後重跑
    @discardableResult
    public func retranscribe(meetingID: UUID, settings: AppSettings, progress: @escaping @Sendable (PipelineProgress) -> Void = { _ in }) async throws -> MeetingBundle {
        try await store.clearRawResponses(meetingID: meetingID)
        return try await process(meetingID: meetingID, settings: settings, progress: progress)
    }

    /// 重新組裝（不打 API）：保留使用者的講者改名與合併
    @discardableResult
    public func reassemble(meetingID: UUID, settings: AppSettings) async throws -> TranscriptDocument {
        let bundle = try await store.load(id: meetingID)
        guard !bundle.isReadOnly else { throw PipelineError.readOnly }
        let plans = bundle.record.processing.chunkPlans.isEmpty
            ? [ChunkPlan(index: 0, startSeconds: 0, endSeconds: bundle.record.audio.durationSeconds, isWholeFile: true)]
            : bundle.record.processing.chunkPlans
        var doc = try await orchestrator.reassemble(meetingID: meetingID, plans: plans, durationSeconds: bundle.record.audio.durationSeconds,
                                                    alignmentConfig: settings.alignment, sttModelID: bundle.record.processing.sttModelID)
        if let old = bundle.transcript {
            for i in doc.speakers.indices {
                if let o = old.speakers.first(where: { $0.id == doc.speakers[i].id }) {
                    doc.speakers[i].displayName = o.displayName
                    doc.speakers[i].mergedInto = o.mergedInto
                    doc.speakers[i].colorIndex = o.colorIndex
                    if !o.needsReview { doc.speakers[i].needsReview = false }
                }
            }
            doc.refreshSegmentReviewFlags()
        }
        try await store.saveTranscript(doc, meetingID: meetingID)
        return doc
    }

    /// 重新摘要：只寫 summary.json
    @discardableResult
    public func resummarize(meetingID: UUID, settings: AppSettings) async throws -> MeetingSummary {
        let bundle = try await store.load(id: meetingID)
        guard let t = bundle.transcript else { throw PipelineError.missingTranscript }
        guard try keyProvider.currentAPIKey() != nil else { throw PipelineError.noAPIKey }
        let s = try await summarize(record: bundle.record, transcript: t, settings: settings)
        try await store.saveSummary(s, meetingID: meetingID)
        return s
    }
}
