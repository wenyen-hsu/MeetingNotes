import SwiftUI
import UniformTypeIdentifiers
import MeetingCore
import Persistence

struct MeetingDetailView: View {
    @Environment(AppModel.self) private var model
    let meetingID: UUID
    @State private var player = PlayerModel()
    @State private var editingTitle = false
    @State private var titleDraft = ""
    @State private var exportDoc: MarkdownDocument?
    @State private var confirmRetranscribe = false

    var body: some View {
        if let bundle = model.bundle(meetingID) {
            let record = bundle.record
            VStack(spacing: 0) {
                #if os(iOS)
                header(record, readOnly: bundle.isReadOnly)
                Divider()
                #endif
                if model.isProcessing(meetingID) || model.processing[meetingID] != nil || isUnfinished(record) {
                    ProcessingView(meetingID: meetingID)
                    Divider()
                }
                if bundle.transcript == nil && !model.isProcessing(meetingID) {
                    notProcessed(record)
                } else if bundle.transcript != nil {
                    #if os(iOS)
                    Picker("", selection: Binding(get: { model.detailTab }, set: { model.detailTab = $0 })) {
                        Text("逐字稿").tag(DetailTab.transcript)
                        Text("會議摘要").tag(DetailTab.summary)
                    }
                    .pickerStyle(.segmented).labelsHidden().padding(.horizontal).padding(.vertical, 8)
                    #endif
                    if model.detailTab == .transcript {
                        TranscriptView(meetingID: meetingID, player: player)
                    } else {
                        SummaryView(meetingID: meetingID)
                    }
                } else {
                    Spacer()
                }
                Divider()
                PlayerBar(player: player)
            }
            #if os(macOS)
            .navigationTitle(Binding(get: { record.title }, set: { newTitle in
                let t = newTitle.trimmingCharacters(in: .whitespaces)
                guard !t.isEmpty, t != record.title, !bundle.isReadOnly else { return }
                Task { await model.updateRecord(meetingID) { $0.title = t } }
            }))
            .navigationSubtitle(subtitle(record, readOnly: bundle.isReadOnly))
            #else
            .navigationTitle(record.title)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar(id: "meeting") { toolbar(bundle) }
            .onAppear { player.load(model.audioURL(record), duration: record.audio.durationSeconds) }
            .onDisappear { player.stop() }
            .onReceive(NotificationCenter.default.publisher(for: .exportMarkdown)) { _ in startExport() }
            .onReceive(NotificationCenter.default.publisher(for: .confirmRetranscribe)) { _ in confirmRetranscribe = true }
            .onReceive(NotificationCenter.default.publisher(for: .playerCommand)) { n in
                guard let c = n.object as? PlayerCommand else { return }
                switch c {
                case .toggle: player.toggle()
                case .back: player.skip(-15)
                case .forward: player.skip(15)
                case .faster: player.setRate(min(2, player.rate + 0.25))
                case .slower: player.setRate(max(0.75, player.rate - 0.25))
                }
            }
            .fileExporter(isPresented: Binding(get: { exportDoc != nil }, set: { if !$0 { exportDoc = nil } }), document: exportDoc,
                          contentType: .plainText, defaultFilename: MarkdownExporter.safeFilename(record.title)) { _ in exportDoc = nil }
            .confirmationDialog("重新轉錄會重新上傳音訊並產生費用", isPresented: $confirmRetranscribe, titleVisibility: .visible) {
                Button(String(format: "重新轉錄（約 US$%.3f，估算）", model.estimate(for: record).cost)) { model.startProcessing(meetingID, retranscribe: true) }
                Button("取消", role: .cancel) {}
            } message: { Text(CostEstimator.disclaimer) }
        }
    }

    func startExport() { Task { if let md = await model.markdown(meetingID) { exportDoc = MarkdownDocument(text: md) } } }

    func subtitle(_ r: MeetingRecord, readOnly: Bool) -> String {
        var parts = [TaipeiDateFormatting.string(r.createdAt, format: "yyyy/MM/dd HH:mm"), TimeFormatting.clock(r.audio.durationSeconds), r.audio.container.uppercased()]
        if let c = r.estimatedCostUSD { parts.append(String(format: "約 US$%.4f（估算）", c)) }
        if readOnly { parts.append("唯讀") }
        return parts.joined(separator: " · ")
    }

    func isUnfinished(_ r: MeetingRecord) -> Bool {
        switch r.status { case .failed, .processing, .cancelled: return true; default: return false }
    }

    @ViewBuilder func header(_ r: MeetingRecord, readOnly: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if editingTitle {
                HStack {
                    TextField("標題", text: $titleDraft).textFieldStyle(.roundedBorder).onSubmit(commitTitle)
                    Button("儲存", action: commitTitle)
                }
            } else {
                HStack {
                    Text(r.title).font(.title2.bold()).lineLimit(2)
                    Button { titleDraft = r.title; editingTitle = true } label: { Image(systemName: "pencil") }
                        .buttonStyle(.borderless).disabled(readOnly).accessibilityLabel("重新命名")
                }
            }
            Text(subtitle(r, readOnly: readOnly)).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }

    func commitTitle() {
        let t = titleDraft.trimmingCharacters(in: .whitespaces)
        editingTitle = false
        guard !t.isEmpty else { return }
        Task { await model.updateRecord(meetingID) { $0.title = t } }
    }

    @ViewBuilder func notProcessed(_ r: MeetingRecord) -> some View {
        let est = model.estimate(for: r)
        ContentUnavailableView {
            Label("尚未轉錄", systemImage: "waveform")
        } description: {
            VStack(spacing: 6) {
                Text(String(format: "預估費用約 US$%.3f（估算，非實際帳單）", est.cost))
                if est.chunks > 1 { Text("將切成約 \(est.chunks) 段處理（每段 \(model.settings.chunking.chunkDurationSeconds / 60) 分鐘、重疊 \(model.settings.chunking.chunkOverlapSeconds) 秒）") }
                if let banner = AppComposition.chunkingModuleBanner(durationSeconds: r.audio.durationSeconds, settings: model.settings) { Text(banner).foregroundStyle(.orange) }
                if !model.hasKey { Text("請先到設定填入 Gemini API Key").foregroundStyle(.red) }
            }
        } actions: {
            VStack(spacing: 12) {
                ExtraVocabularyEditor(meetingID: meetingID)
                Button { model.requestProcessing(meetingID) } label: { Label("開始轉錄", systemImage: "text.bubble") }
                    .buttonStyle(.borderedProminent).controlSize(.large).disabled(!model.hasKey)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    @ToolbarContentBuilder func toolbar(_ b: MeetingBundle) -> some CustomizableToolbarContent {
        #if os(macOS)
        ToolbarItem(id: "viewMode", placement: .principal) {
            Picker("檢視", selection: Binding(get: { model.detailTab }, set: { model.detailTab = $0 })) {
                Label("逐字稿", systemImage: "text.alignleft").tag(DetailTab.transcript)
                Label("會議摘要", systemImage: "list.bullet.clipboard").tag(DetailTab.summary)
            }
            .pickerStyle(.segmented)
            .labelStyle(.titleOnly)
            .disabled(b.transcript == nil)
            .help("切換逐字稿／會議摘要（⌘1／⌘2）")
        }
        #endif
        ToolbarItem(id: "transcribe", placement: .primaryAction) {
            if model.isProcessing(meetingID) {
                Button { model.cancelProcessing(meetingID) } label: { Label("取消處理", systemImage: "stop.circle") }.help("取消處理（⌘.）")
            } else if b.transcript == nil {
                Button { model.requestProcessing(meetingID) } label: { Label("開始轉錄", systemImage: "waveform.badge.magnifyingglass") }
                    .disabled(!model.hasKey).help("開始轉錄（⌘R）")
            } else {
                Button { confirmRetranscribe = true } label: { Label("重新轉錄", systemImage: "arrow.clockwise") }
                    .disabled(!model.hasKey || b.isReadOnly).help("重新轉錄（⇧⌘R）")
            }
        }
        ToolbarItem(id: "share", placement: .primaryAction) {
            ShareLink(item: MarkdownExporter.render(bundle: b), subject: Text(b.record.title), preview: SharePreview(b.record.title)) {
                Label("分享", systemImage: "square.and.arrow.up")
            }
            .help("分享 Markdown")
        }
        ToolbarItem(id: "more", placement: .primaryAction) {
            Menu {
                Button { Task { await model.reassemble(meetingID) } } label: { Label("重新組裝（不呼叫 API）", systemImage: "square.stack.3d.up") }
                    .disabled(b.transcript == nil || model.isProcessing(meetingID) || b.isReadOnly)
                Button { Task { await model.resummarize(meetingID) } } label: { Label("重新產生摘要", systemImage: "sparkles") }
                    .disabled(b.transcript == nil || model.isProcessing(meetingID) || !model.hasKey)
                Divider()
                Button { startExport() } label: { Label("匯出 Markdown…", systemImage: "square.and.arrow.down.on.square") }
                Button { Task { if let md = await model.markdown(meetingID) { Platform.copy(md) } } } label: { Label("拷貝 Markdown", systemImage: "doc.on.doc") }
            } label: { Label("更多", systemImage: "ellipsis.circle") }
            .help("更多動作")
        }
    }
}

struct ExtraVocabularyEditor: View {
    @Environment(AppModel.self) private var model
    let meetingID: UUID
    @State private var text = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("本次會議額外詞彙（選填，逗號或換行分隔）").font(.caption).foregroundStyle(.secondary)
            TextField("例如：專案代號、人名、產品名", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
                .onChange(of: text) { _, _ in save() }
        }
        .frame(maxWidth: 420)
        .onAppear { text = model.bundle(meetingID)?.record.extraVocabulary.joined(separator: ", ") ?? "" }
    }
    func save() {
        let words = VocabularyNormalizer.normalize(text.components(separatedBy: CharacterSet(charactersIn: ",，\n"))).words
        guard words != model.bundle(meetingID)?.record.extraVocabulary else { return }
        Task { await model.updateRecord(meetingID) { $0.extraVocabulary = words } }
    }
}

struct MarkdownDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = String(data: configuration.file.regularFileContents ?? Data(), encoding: .utf8) ?? "" }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}

struct PlayerBar: View {
    @Bindable var player: PlayerModel
    var body: some View {
        HStack(spacing: 14) {
            Button { player.skip(-15) } label: { Image(systemName: "gobackward.15") }.accessibilityLabel("倒退 15 秒")
            Button { player.toggle() } label: { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").frame(width: 20) }.accessibilityLabel(player.isPlaying ? "暫停" : "播放")
            Button { player.skip(15) } label: { Image(systemName: "goforward.15") }.accessibilityLabel("快轉 15 秒")
            Text(TimeFormatting.clock(player.currentTime)).font(.caption.monospacedDigit())
            Slider(value: Binding(get: { player.currentTime }, set: { player.seek($0) }), in: 0...max(player.duration, 1))
            Text(TimeFormatting.clock(player.duration)).font(.caption.monospacedDigit())
            Menu {
                ForEach([0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { r in Button("\(r, specifier: "%.2g")×") { player.setRate(Float(r)) } }
            } label: { Text("\(player.rate, specifier: "%.2g")×").font(.caption.monospacedDigit()) }
            .fixedSize()
        }
        .buttonStyle(.borderless)
        .padding(.horizontal).padding(.vertical, 8)
        .background(.bar)
    }
}
