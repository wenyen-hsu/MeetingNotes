import SwiftUI
import MeetingCore

struct ProcessingView: View {
    @Environment(AppModel.self) private var model
    let meetingID: UUID

    static let stages: [PipelineStage] = [.preparing, .chunking, .uploading, .transcribing, .parsing, .stitching, .converting, .summarizing]

    var body: some View {
        let state = model.processing[meetingID]
        let record = model.bundle(meetingID)?.record
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("處理進度").font(.headline)
                Spacer()
                if model.isProcessing(meetingID) {
                    Button(role: .destructive) { model.cancelProcessing(meetingID) } label: { Label("取消", systemImage: "xmark.circle") }
                }
            }
            if let p = state?.progress {
                StageBar(current: p.stage, running: state?.isRunning ?? false)
                if p.chunkPlans.count > 1 {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(p.chunkPlans, id: \.index) { plan in
                            HStack {
                                Text(plan.label).font(.callout.monospacedDigit())
                                Spacer()
                                chunkStateView(p.chunkStates[plan.index] ?? .pending)
                            }
                        }
                    }
                    .padding(10).background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
                }
            } else if let record, case .processing = record.status {
                Text("上次處理未完成，可以按「繼續處理」從未完成的段落續跑。").foregroundStyle(.secondary)
            }
            if let msg = state?.errorMessage ?? failedMessage(record) {
                VStack(alignment: .leading, spacing: 8) {
                    Label(msg, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    HStack {
                        Button("重試失敗的段落") { model.requestProcessing(meetingID) }.buttonStyle(.borderedProminent)
                        Button("拷貝診斷資訊") { Platform.copy(diagnostics(msg, record)) }
                    }
                    Text("已完成的段落不會重新上傳。").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let record, let banner = AppComposition.chunkingModuleBanner(durationSeconds: record.audio.durationSeconds, settings: model.settings) {
                Label(banner, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
        .padding()
    }

    func failedMessage(_ r: MeetingRecord?) -> String? {
        if case let .failed(_, m) = r?.status { return m }
        return nil
    }

    func diagnostics(_ msg: String, _ r: MeetingRecord?) -> String {
        var lines = ["MeetingNotes 診斷資訊", "錯誤：\(model.redactor.redact(msg))"]
        if let r {
            lines.append("音檔長度：\(Int(r.audio.durationSeconds)) 秒、格式：\(r.audio.container)")
            lines.append("STT 模型：\(r.processing.sttModelID)；摘要模型：\(r.processing.summaryModelID)")
            lines.append("切片：\(r.processing.chunking.enableChunking ? "開" : "關")（\(r.processing.chunking.chunkDurationSeconds)/\(r.processing.chunking.chunkOverlapSeconds) 秒），計畫 \(r.processing.chunkPlans.count) 段，完成 \(r.processing.completedChunkIndices.count) 段")
        }
        return lines.joined(separator: "\n")
    }

    @ViewBuilder func chunkStateView(_ s: ChunkState) -> some View {
        switch s {
        case .pending: Text("等待中").foregroundStyle(.secondary)
        case .running(let st): HStack(spacing: 4) { ProgressView().controlSize(.small); Text(st.displayName) }
        case .done: Label("完成", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let m): Label(m, systemImage: "xmark.octagon.fill").foregroundStyle(.red).lineLimit(2)
        }
    }
}

struct StageBar: View {
    let current: PipelineStage
    let running: Bool
    var body: some View {
        let stages = ProcessingView.stages
        let idx = stages.firstIndex(of: current) ?? (current == .completed ? stages.count : -1)
        ViewThatFits {
            HStack(spacing: 6) { items(stages, idx) }
            VStack(alignment: .leading, spacing: 4) { items(stages, idx) }
        }
    }

    @ViewBuilder func items(_ stages: [PipelineStage], _ idx: Int) -> some View {
        ForEach(Array(stages.enumerated()), id: \.offset) { i, s in
            HStack(spacing: 4) {
                if i < idx { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                else if i == idx && running { ProgressView().controlSize(.small) }
                else { Image(systemName: "circle").foregroundStyle(.secondary) }
                Text(s.displayName).font(.caption).foregroundStyle(i <= idx ? .primary : .secondary)
            }
            if i < stages.count - 1 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
        }
    }
}
