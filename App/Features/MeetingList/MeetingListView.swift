import SwiftUI
import MeetingCore

struct MeetingListView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Binding var showRecorder: Bool
    @Binding var showImporter: Bool
    @Binding var showSettings: Bool
    @State private var query = ""
    @State private var pendingDelete: MeetingRecord?

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selectedMeetingID) {
            ForEach(Self.sections(model.filteredMeetings(query)), id: \.title) { section in
                Section(section.title) {
                    ForEach(section.items) { m in
                        MeetingRow(record: m, reviewCount: model.bundle(m.id)?.transcript?.speakersNeedingReview.count ?? 0,
                                   isRunning: model.isProcessing(m.id))
                            .tag(m.id)
                            .contextMenu { menu(m) }
                            #if os(iOS)
                            .swipeActions { Button(role: .destructive) { pendingDelete = m } label: { Label("刪除", systemImage: "trash") } }
                            #endif
                    }
                }
            }
        }
        #if os(macOS)
        .listStyle(.sidebar)
        .onDeleteCommand { if let id = model.selectedMeetingID { trashWithUndo(id) } }
        #endif
        .overlay {
            if model.meetings.isEmpty {
                ContentUnavailableView {
                    Label("尚無會議", systemImage: "waveform")
                } description: {
                    Text(model.hasKey ? "按上方的錄音或匯入按鈕開始" : "先到設定填入 Gemini API Key")
                } actions: {
                    #if DEBUG && os(iOS)
                    Button("建立示範會議（Debug／Mock）") { Task { await model.createDemoMeeting() } }.font(.caption)
                    #endif
                }
            } else if !query.isEmpty && model.filteredMeetings(query).isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .searchable(text: $query, placement: .sidebar, prompt: "搜尋標題與逐字稿")
        .navigationTitle("會議")
        .toolbar {
            ToolbarItemGroup {
                Button { showRecorder = true } label: { Label("新錄音", systemImage: "record.circle") }.help("新錄音（⌘N）")
                Button { showImporter = true } label: { Label("匯入音檔", systemImage: "square.and.arrow.down") }.help("匯入音檔（⌘O）")
                #if os(iOS)
                Button { showSettings = true } label: { Label("設定", systemImage: "gear") }
                #endif
            }
        }
        .confirmationDialog("刪除會議？", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
            Button("刪除（含音檔與轉錄結果）", role: .destructive) { if let m = pendingDelete { trashWithUndo(m.id) }; pendingDelete = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: .deleteSelectedMeeting)) { _ in
            if let id = model.selectedMeetingID { trashWithUndo(id) }
        }
        .refreshable { await model.refresh() }
    }

    /// HIG Rule 5.5：Delete 鍵刪除、⌘Z 復原（不另跳確認視窗）
    func trashWithUndo(_ id: UUID) {
        let model = self.model
        let undo = undoManager
        Task {
            guard await model.trash(id) else { return }
            undo?.registerUndo(withTarget: model) { m in Task { @MainActor in await m.restore(id) } }
            undo?.setActionName("刪除會議")
        }
    }

    @ViewBuilder func menu(_ m: MeetingRecord) -> some View {
        Button { model.requestProcessing(m.id) } label: { Label(model.bundle(m.id)?.transcript == nil ? "開始轉錄" : "重新處理", systemImage: "waveform.badge.magnifyingglass") }
            .disabled(model.isProcessing(m.id))
        Button { Task { if let md = await model.markdown(m.id) { Platform.copy(md) } } } label: { Label("拷貝 Markdown", systemImage: "doc.on.doc") }
        #if os(macOS)
        Button { NSWorkspace.shared.activateFileViewerSelecting([model.audioURL(m)]) } label: { Label("在 Finder 中顯示音檔", systemImage: "folder") }
        #endif
        Divider()
        #if os(macOS)
        Button(role: .destructive) { trashWithUndo(m.id) } label: { Label("移到垃圾桶", systemImage: "trash") }
        #else
        Button(role: .destructive) { pendingDelete = m } label: { Label("刪除", systemImage: "trash") }
        #endif
    }

    struct DateSection { let title: String; let items: [MeetingRecord] }

    /// 依日期分組（今天／昨天／過去 7 天／本月／更早；以台北時區計算）
    static func sections(_ meetings: [MeetingRecord], now: Date = Date()) -> [DateSection] {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TaipeiDateFormatting.timeZone
        let today = cal.startOfDay(for: now)
        func bucket(_ d: Date) -> String {
            let day = cal.startOfDay(for: d)
            let diff = cal.dateComponents([.day], from: day, to: today).day ?? 0
            if diff <= 0 { return "今天" }
            if diff == 1 { return "昨天" }
            if diff < 7 { return "過去 7 天" }
            if cal.isDate(d, equalTo: now, toGranularity: .month) { return "本月" }
            return TaipeiDateFormatting.string(d, format: "yyyy 年 M 月")
        }
        var order: [String] = []
        var groups: [String: [MeetingRecord]] = [:]
        for m in meetings {
            let b = bucket(m.createdAt)
            if groups[b] == nil { order.append(b) }
            groups[b, default: []].append(m)
        }
        return order.map { DateSection(title: $0, items: groups[$0]!) }
    }
}

struct MeetingRow: View {
    let record: MeetingRecord
    let reviewCount: Int
    let isRunning: Bool

    var body: some View {
        HStack(spacing: 8) {
            statusIcon.frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title).lineLimit(1)
                Text("\(TaipeiDateFormatting.string(record.createdAt, format: "HH:mm")) · \(TimeFormatting.clock(record.audio.durationSeconds))\(statusText.map { " · " + $0 } ?? "")")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .badge(reviewCount)
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(record.title)，\(isRunning ? "處理中" : record.status.label)\(reviewCount > 0 ? "，\(reviewCount) 位講者需確認" : "")")
    }

    var statusText: String? {
        if isRunning { return "處理中" }
        switch record.status {
        case .recorded: return "未轉錄"
        case .failed: return "失敗"
        case .cancelled: return "已取消"
        case .processing: return "未完成"
        case .completed: return nil
        }
    }

    @ViewBuilder var statusIcon: some View {
        if isRunning {
            ProgressView().controlSize(.small)
        } else {
            switch record.status {
            case .completed: Image(systemName: "text.bubble").foregroundStyle(.tint)
            case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            case .recorded: Image(systemName: "waveform").foregroundStyle(.secondary)
            case .processing, .cancelled: Image(systemName: "pause.circle").foregroundStyle(.secondary)
            }
        }
    }
}
