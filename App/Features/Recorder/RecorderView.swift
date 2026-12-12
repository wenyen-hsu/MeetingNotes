import SwiftUI
import Combine
import MeetingCore
import AudioCapture

struct RecorderView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var rec: RecordingController { model.recording }

    var body: some View {
        @Bindable var rec = model.recording
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 16) {
                        Text(TimeFormatting.clock(rec.elapsed)).font(.system(size: 44, weight: .medium, design: .monospaced))
                        WaveformView(levels: rec.levels).frame(height: 60)
                        HStack(spacing: 28) {
                            if rec.isActive {
                                Button { rec.togglePause() } label: {
                                    Image(systemName: rec.state == .recording ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 44))
                                }.buttonStyle(.plain).accessibilityLabel(rec.state == .recording ? "暫停" : "繼續")
                            }
                            Button { Task { await toggleRecord() } } label: {
                                Image(systemName: rec.isActive ? "stop.circle.fill" : "record.circle").font(.system(size: 64)).foregroundStyle(.red)
                            }
                            .buttonStyle(.plain).accessibilityLabel(rec.isActive ? "停止錄音" : "開始錄音").disabled(rec.savedID != nil)
                            .keyboardShortcut("r", modifiers: [.command, .option])
                        }
                        if rec.state == .interrupted { Text("已暫停，按繼續恢復").foregroundStyle(.orange) }
                        if rec.isActive {
                            if rec.origin == .watch { Label("由 Apple Watch 開始；可在手錶上結束", systemImage: "applewatch").font(.caption).foregroundStyle(.secondary) }
                            #if os(iOS)
                            Text("錄音中可切換 App 或鎖定螢幕；請勿強制關閉 App").font(.caption).foregroundStyle(.secondary)
                            #else
                            Text("錄音中請勿結束 App").font(.caption).foregroundStyle(.secondary)
                            #endif
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                if rec.permissionDenied {
                    Section {
                        Text("沒有麥克風權限。請到系統設定允許「會議紀錄」使用麥克風。")
                        Button("前往系統設定") { Platform.openPrivacySettings() }
                    }
                }
                Section("會議資訊（可稍後修改）") {
                    TextField("標題（預設：會議 日期時間）", text: $rec.title)
                    TextField("本次會議額外詞彙（以逗號或換行分隔）", text: $rec.extraVocabulary, axis: .vertical)
                    Text("錄音品質：\(model.settings.recordingPresetKind.displayName)").font(.caption).foregroundStyle(.secondary)
                }
                if let id = rec.savedID, let record = model.bundle(id)?.record {
                    Section("錄音完成") {
                        LabeledContent("長度", value: TimeFormatting.clock(record.audio.durationSeconds))
                        let est = model.estimate(for: record)
                        LabeledContent("預估費用", value: String(format: "約 US$%.3f（估算）", est.cost))
                        if est.chunks > 1 { LabeledContent("預估切片", value: "約 \(est.chunks) 段") }
                        if model.isProcessing(id) {
                            Label("已開始轉錄", systemImage: "waveform.badge.magnifyingglass").foregroundStyle(.secondary)
                        } else {
                            Button("開始處理") { model.requestProcessing(id); dismiss() }
                                .buttonStyle(.borderedProminent).disabled(!model.hasKey).keyboardShortcut(.defaultAction)
                        }
                        if !model.hasKey { Text("請先到設定填入 Gemini API Key").font(.caption).foregroundStyle(.red) }
                    }
                }
                if let msg = rec.errorMessage { Section { Text(msg).foregroundStyle(.red) } }
            }
            .formStyle(.grouped)
            .navigationTitle("新錄音")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(rec.savedID == nil ? (rec.isActive ? "隱藏" : "取消") : "完成") { dismiss() }
                }
                if rec.isActive {
                    ToolbarItem(placement: .destructiveAction) {
                        Button("捨棄錄音", role: .destructive) { rec.cancel(); dismiss() }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 560)
        #endif
        .onAppear { if rec.savedID != nil && !rec.isActive { rec.reset() } }
    }

    func toggleRecord() async {
        if rec.isActive { await rec.stop() } else { try? await rec.start() }
    }
}

struct WaveformView: View {
    let levels: [Float]
    var body: some View {
        Canvas { ctx, size in
            let n = max(levels.count, 1)
            let w = size.width / CGFloat(600)
            for (i, l) in levels.enumerated() {
                let h = max(1, CGFloat(l) * size.height)
                let x = size.width - CGFloat(n - i) * w
                ctx.fill(Path(CGRect(x: x, y: (size.height - h) / 2, width: max(w - 0.5, 0.5), height: h)), with: .color(.red.opacity(0.7)))
            }
        }
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 6))
        .accessibilityLabel("即時波形")
    }
}
