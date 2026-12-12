import Foundation
import AVFoundation
import MeetingCore

public enum ChunkExportError: Error, LocalizedError {
    case exportFailed(String)
    public var errorDescription: String? { if case .exportFailed(let m) = self { return "切片匯出失敗：\(m)" }; return nil }
}

/// 4.4：固定網格切片（D=chunkDurationSeconds 含重疊、O=chunkOverlapSeconds）
public struct FixedWindowSegmentationStrategy: AudioSegmentationStrategy {
    public enum ExportMode: Sendable { case reencodeAppleM4A, passthrough }
    public var exportMode: ExportMode = .reencodeAppleM4A

    public init(exportMode: ExportMode = .reencodeAppleM4A) { self.exportMode = exportMode }

    public func plan(totalDurationSeconds t: Double, config: ChunkingConfig) -> [ChunkPlan] {
        let d = Double(config.chunkDurationSeconds), o = Double(config.chunkOverlapSeconds)
        guard config.enableChunking, t > d, d > o, o >= 0 else {
            return [ChunkPlan(index: 0, startSeconds: 0, endSeconds: t, isWholeFile: true)]
        }
        var plans: [ChunkPlan] = []
        var start = 0.0
        while true {
            let end = min(start + d, t)
            plans.append(ChunkPlan(index: plans.count, startSeconds: start, endSeconds: end, isWholeFile: false))
            if end >= t { break }
            start = end - o
        }
        return plans
    }

    public func export(_ plan: ChunkPlan, from source: AudioAsset, sourceURL: URL, to directory: URL) async throws -> AudioChunkFile {
        if plan.isWholeFile {
            return AudioChunkFile(plan: plan, fileURL: sourceURL, uploadFormat: UploadMIMEDecision.format(forContainer: source.container))
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let out = directory.appendingPathComponent(String(format: "chunk-%03d.m4a", plan.index))
        try? FileManager.default.removeItem(at: out)
        let asset = AVURLAsset(url: sourceURL)
        let preset = exportMode == .passthrough ? AVAssetExportPresetPassthrough : AVAssetExportPresetAppleM4A
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw ChunkExportError.exportFailed("無法建立 AVAssetExportSession")
        }
        session.outputURL = out
        session.outputFileType = .m4a
        session.timeRange = CMTimeRange(start: CMTime(seconds: plan.startSeconds, preferredTimescale: 44_100),
                                        duration: CMTime(seconds: plan.durationSeconds, preferredTimescale: 44_100))
        let box = SessionBox(session)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                box.session.exportAsynchronously {
                    switch box.session.status {
                    case .completed: cont.resume()
                    case .cancelled: cont.resume(throwing: CancellationError())
                    default: cont.resume(throwing: ChunkExportError.exportFailed(box.session.error?.localizedDescription ?? "未知錯誤"))
                    }
                }
            }
        } onCancel: { box.session.cancelExport() }
        return AudioChunkFile(plan: plan, fileURL: out, uploadFormat: .m4a)
    }
}

private final class SessionBox: @unchecked Sendable {
    let session: AVAssetExportSession
    init(_ s: AVAssetExportSession) { session = s }
}
