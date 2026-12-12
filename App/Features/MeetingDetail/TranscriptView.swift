import SwiftUI
import MeetingCore

struct TranscriptView: View {
    @Environment(AppModel.self) private var model
    let meetingID: UUID
    @Bindable var player: PlayerModel
    @State private var matchIndex = 0
    @FocusState private var findFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editing: TranscriptSegment?
    @State private var editText = ""
    @State private var speakerSheet: SpeakerProfile?

    var transcript: TranscriptDocument? { model.bundle(meetingID)?.transcript }
    var query: String { model.findQuery }
    var showRaw: Bool { model.showRawText }
    var readOnly: Bool { model.bundle(meetingID)?.isReadOnly ?? true }

    var matches: [UUID] {
        guard let t = transcript, !query.isEmpty else { return [] }
        return t.segments.filter { $0.text.localizedCaseInsensitiveContains(query) || $0.rawText.localizedCaseInsensitiveContains(query) }.map(\.id)
    }

    var currentSegmentID: UUID? {
        guard let t = transcript, player.isPlaying || player.currentTime > 0 else { return nil }
        return t.segments.last { $0.startSeconds <= player.currentTime + 0.05 }?.id
    }

    var body: some View {
        if let t = transcript {
            VStack(spacing: 0) {
                #if os(macOS)
                if model.findBarVisible { findBar; Divider() }
                #else
                toolbarRow
                #endif
                banners(t)
                ScrollViewReader { proxy in
                    List {
                        ForEach(t.segments) { seg in
                            SegmentRow(segment: seg, transcript: t, showRaw: showRaw, query: query,
                                       isCurrent: seg.id == currentSegmentID, isMatch: matches.indices.contains(matchIndex) && matches[matchIndex] == seg.id,
                                       onSpeakerTap: { speakerSheet = t.speaker(seg.speakerID) })
                                .id(seg.id)
                                .contentShape(Rectangle())
                                .onTapGesture { player.seek(seg.startSeconds); if !player.isPlaying { player.toggle() } }
                                .contextMenu {
                                    Button("從這裡播放") { player.seek(seg.startSeconds); if !player.isPlaying { player.toggle() } }
                                    Button("編輯文字") { editText = seg.text; editing = seg }.disabled(readOnly)
                                    Button("複製") { Platform.copy(seg.text) }
                                }
                                #if os(iOS)
                                .onLongPressGesture { if !readOnly { editText = seg.text; editing = seg } }
                                #endif
                        }
                    }
                    .listStyle(.plain)
                    .onChange(of: currentSegmentID) { _, id in if model.autoScroll, let id { withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(id, anchor: .center) } } }
                    .onChange(of: matchIndex) { _, _ in if matches.indices.contains(matchIndex) { withAnimation { proxy.scrollTo(matches[matchIndex], anchor: .center) } } }
                    .onChange(of: query) { _, _ in matchIndex = 0; if let f = matches.first { proxy.scrollTo(f, anchor: .center) } }
                    .onChange(of: model.findRequest) { _, r in step(r.delta) }
                }
            }
            .sheet(item: $editing) { seg in editSheet(seg) }
            .sheet(item: $speakerSheet) { sp in SpeakerSheet(meetingID: meetingID, speakerID: sp.id).environment(model) }
        }
    }

    func step(_ delta: Int) {
        guard !matches.isEmpty else { return }
        matchIndex = (matchIndex + delta + matches.count) % matches.count
    }

    var matchCounter: some View {
        Text(matches.isEmpty ? (query.isEmpty ? "" : "找不到") : "\(matchIndex + 1)／\(matches.count)")
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
    }

    /// macOS 尋找列（⌘F 開啟、Return／⌘G 下一個、⇧⌘G 上一個、Esc 關閉）
    var findBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("尋找逐字稿（繁體或原文）", text: Binding(get: { model.findQuery }, set: { model.findQuery = $0 }))
                .textFieldStyle(.roundedBorder)
                .focused($findFocused)
                .onSubmit { step(+1) }
                #if os(macOS)
                .onExitCommand { model.hideFindBar() }
                #endif
            matchCounter
            ControlGroup {
                Button { step(-1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel("上一個").help("上一個（⇧⌘G）")
                Button { step(+1) } label: { Image(systemName: "chevron.right") }.accessibilityLabel("下一個").help("下一個（⌘G）")
            }
            .disabled(matches.isEmpty)
            .fixedSize()
            Button("完成") { model.hideFindBar() }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(.bar)
        .task(id: model.findFocusToken) {
            try? await Task.sleep(nanoseconds: 50_000_000)
            findFocused = true
        }
    }

    var toolbarRow: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜尋逐字稿（繁體或原文）", text: Binding(get: { model.findQuery }, set: { model.findQuery = $0 })).textFieldStyle(.plain)
            if !query.isEmpty {
                matchCounter
                Button { step(-1) } label: { Image(systemName: "chevron.up") }.disabled(matches.isEmpty).accessibilityLabel("上一個")
                Button { step(+1) } label: { Image(systemName: "chevron.down") }.disabled(matches.isEmpty).accessibilityLabel("下一個")
            }
            Divider().frame(height: 16)
            Toggle("顯示原文", isOn: Binding(get: { model.showRawText }, set: { model.showRawText = $0 })).toggleStyle(.switch).controlSize(.small).fixedSize()
            Toggle("自動捲動", isOn: Binding(get: { model.autoScroll }, set: { model.autoScroll = $0 })).toggleStyle(.switch).controlSize(.small).fixedSize()
        }
        .buttonStyle(.borderless)
        .padding(.horizontal).padding(.vertical, 6)
    }

    @ViewBuilder func banners(_ t: TranscriptDocument) -> some View {
        if t.isConversionDegraded {
            Label("繁中轉換降級：只做單字轉換，可能漏掉詞彙轉換", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange).padding(.horizontal)
        }
        if t.speakers.filter({ $0.mergedInto == nil }).count > 8 {
            Label("講者數異常，可能需要合併", systemImage: "person.3").font(.caption).foregroundStyle(.orange).padding(.horizontal)
        }
        let review = t.speakersNeedingReview
        if !review.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label("需確認講者（\(review.count)）", systemImage: "person.crop.circle.badge.questionmark").font(.callout.bold())
                ForEach(review) { sp in
                    HStack {
                        Circle().fill(SpeakerPalette.color(sp.colorIndex)).frame(width: 10, height: 10)
                        Text(sp.resolvedDisplayName)
                        Text(reasonText(sp.reviewReasons)).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if let target = sp.suggestedMergeTargetID {
                            Button("合併到 \(t.displayName(forSpeaker: target))") { mutate { $0.merge(speaker: sp.id, into: target) } }
                        }
                        Button("保持獨立") { mutate { $0.keepIndependent(speaker: sp.id) } }
                        Button("合併…") { speakerSheet = sp }
                    }
                    .font(.caption)
                    .disabled(readOnly)
                }
            }
            .padding(10)
            .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal)
        }
    }

    func reasonText(_ r: [ReviewReason]) -> String {
        r.map { switch $0 {
        case .noOverlapEvidence: return "切片接縫處無足夠證據"
        case .lowDominance: return "重疊區多人同時說話"
        case .lowCoverage: return "重疊區對齊信心低"
        case .ambiguousMatch: return "對應不明確"
        case .chunkingModuleUnavailable: return "切片模組不可用"
        } }.joined(separator: "、")
    }

    func mutate(_ f: (inout TranscriptDocument) -> Void) {
        guard var t = transcript else { return }
        f(&t)
        Task { await model.saveTranscript(meetingID, t) }
    }

    func editSheet(_ seg: TranscriptSegment) -> some View {
        NavigationStack {
            Form {
                Section("原文（模型輸出，不會被修改）") { Text(seg.rawText).foregroundStyle(.secondary).textSelection(.enabled) }
                Section("顯示文字") { TextEditor(text: $editText).frame(minHeight: 120) }
            }
            .formStyle(.grouped)
            .navigationTitle("編輯段落")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { editing = nil } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") {
                        mutate { t in if let i = t.segments.firstIndex(where: { $0.id == seg.id }) { t.segments[i].text = editText; t.segments[i].isEdited = true } }
                        editing = nil
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 360)
        #endif
    }
}

struct SegmentRow: View {
    let segment: TranscriptSegment
    let transcript: TranscriptDocument
    let showRaw: Bool
    let query: String
    let isCurrent: Bool
    let isMatch: Bool
    let onSpeakerTap: () -> Void
    @State private var hovering = false

    var body: some View {
        let sp = transcript.speaker(segment.speakerID)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button(action: onSpeakerTap) {
                    HStack(spacing: 4) {
                        Circle().fill(SpeakerPalette.color(sp?.colorIndex ?? 0)).frame(width: 10, height: 10)
                        Text(transcript.displayName(forSpeaker: segment.speakerID)).font(.subheadline.bold())
                    }
                }.buttonStyle(.plain).accessibilityLabel("講者 \(transcript.displayName(forSpeaker: segment.speakerID))，按一下改名或合併")
                Text("[\(TimeFormatting.hms(segment.startSeconds))]").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                if transcript.segmentNeedsReview(segment) { Image(systemName: "questionmark.circle").foregroundStyle(.orange).font(.caption) }
                if segment.isEdited { Text("已編輯").font(.caption2).foregroundStyle(.secondary) }
            }
            Text(highlighted(showRaw ? segment.rawText : segment.text)).textSelection(.enabled)
        }
        .padding(.vertical, 4)
        .onHover { hovering = $0 }
        .listRowBackground(isCurrent ? Color.accentColor.opacity(0.14) : (isMatch ? Color.yellow.opacity(0.18) : (hovering ? Color.primary.opacity(0.05) : Color.clear)))
        .help("按一下從 \(TimeFormatting.hms(segment.startSeconds)) 播放")
    }

    func highlighted(_ s: String) -> AttributedString {
        var a = AttributedString(s)
        guard !query.isEmpty else { return a }
        var searchRange = a.startIndex..<a.endIndex
        while let r = a[searchRange].range(of: query, options: .caseInsensitive) {
            a[r].backgroundColor = .yellow.opacity(0.5)
            searchRange = r.upperBound..<a.endIndex
        }
        return a
    }
}

struct SpeakerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let meetingID: UUID
    let speakerID: String
    @State private var name = ""
    @State private var color = 0
    @State private var mergeTarget = ""

    var body: some View {
        let t = model.bundle(meetingID)?.transcript
        let sp = t?.speakers.first { $0.id == speakerID }
        NavigationStack {
            Form {
                Section("講者名稱（全會議套用）") {
                    TextField(sp?.defaultDisplayName ?? "講者", text: $name)
                }
                Section("顏色") {
                    HStack {
                        ForEach(0..<SpeakerPalette.colors.count, id: \.self) { i in
                            Circle().fill(SpeakerPalette.color(i)).frame(width: 22, height: 22)
                                .overlay(Circle().stroke(.primary, lineWidth: color == i ? 2 : 0))
                                .onTapGesture { color = i }
                        }
                    }
                }
                Section("合併講者") {
                    if let merged = sp?.mergedInto {
                        Text("已合併到 \(t?.displayName(forSpeaker: merged) ?? merged)")
                        Button("復原合併") { apply { $0.unmerge(speaker: speakerID) }; dismiss() }
                    } else {
                        Picker("合併到", selection: $mergeTarget) {
                            Text("（不合併）").tag("")
                            ForEach((t?.speakers ?? []).filter { $0.id != speakerID && $0.mergedInto == nil }) { o in Text(o.resolvedDisplayName).tag(o.id) }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(sp?.resolvedDisplayName ?? "講者")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") {
                        apply { doc in
                            doc.rename(speaker: speakerID, to: name)
                            if let i = doc.speakers.firstIndex(where: { $0.id == doc.resolvedSpeakerID(speakerID) }) { doc.speakers[i].colorIndex = color }
                            if !mergeTarget.isEmpty { doc.merge(speaker: speakerID, into: mergeTarget) }
                        }
                        dismiss()
                    }
                }
            }
            .onAppear { name = sp?.displayName ?? ""; color = sp?.colorIndex ?? 0 }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 380)
        #endif
    }

    func apply(_ f: (inout TranscriptDocument) -> Void) {
        guard var t = model.bundle(meetingID)?.transcript else { return }
        f(&t)
        Task { await model.saveTranscript(meetingID, t) }
    }
}
