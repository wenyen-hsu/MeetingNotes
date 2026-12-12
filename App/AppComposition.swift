import Foundation
import MeetingCore
import GeminiClient
import TranscriptParsing
import ChineseConversion
import Summarization
import Persistence
import Orchestration
#if canImport(ChunkingAndStitching)
import ChunkingAndStitching
#endif

/// 唯一的組裝點（composition root）
enum AppComposition {
    static var isChunkingModuleAvailable: Bool {
        #if canImport(ChunkingAndStitching)
        return true
        #else
        return false
        #endif
    }

    static func segmentation(settings: AppSettings) -> (any AudioSegmentationStrategy, any SpeakerAlignmentEngine) {
        #if canImport(ChunkingAndStitching)
        if settings.chunking.enableChunking { return (FixedWindowSegmentationStrategy(), OverlapSpeakerAlignmentEngine()) }
        #endif
        return (PassthroughSegmentationStrategy(), SingleChunkAlignmentEngine())
    }

    /// 切片模組已移除且音檔超過上限時的提示
    static func chunkingModuleBanner(durationSeconds: Double, settings: AppSettings) -> String? {
        guard !isChunkingModuleAvailable, durationSeconds > Double(settings.chunking.chunkDurationSeconds) else { return nil }
        return "切片模組已移除；超過官方說話者區分上限的音檔將可能失敗"
    }

    static func converter(settings: AppSettings) -> any TraditionalChineseConverting {
        ChineseConverterFactory.make(enabled: settings.enableOpenCCS2TWP)
    }

    static func transport(useMock: Bool) -> any HTTPTransport {
        #if DEBUG
        if useMock { return DemoMockServer.shared.transport }
        #endif
        return productionTransport
    }

    static let productionTransport = URLSessionHTTPTransport()
    static let log: any LogSink = OSLogSink()

    static func pipeline(settings: AppSettings, store: any MeetingStore, keyProvider: any APIKeyProviding, useMock: Bool) -> MeetingPipeline {
        let transport = transport(useMock: useMock)
        let (seg, align) = segmentation(settings: settings)
        let client = GeminiTranscribeClient(transport: transport, keyProvider: keyProvider, log: log)
        let orchestrator = TranscriptionOrchestrator(segmentation: seg, alignment: align, transcription: client, parser: TranscriptParser(),
                                                     converter: converter(settings: settings), store: store, log: log)
        let summarizer = MeetingSummaryClient(transport: GeminiAuthenticatedTransport(transport: transport, keyProvider: keyProvider, log: log))
        return MeetingPipeline(store: store, orchestrator: orchestrator, summarizer: summarizer, keyProvider: keyProvider)
    }

    static func transcriptionService(keyProvider: any APIKeyProviding, useMock: Bool) -> any TranscriptionService {
        GeminiTranscribeClient(transport: transport(useMock: useMock), keyProvider: keyProvider, log: log)
    }
}
