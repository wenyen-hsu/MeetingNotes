import SwiftUI
import MeetingCore

struct SummaryView: View {
    @Environment(AppModel.self) private var model
    let meetingID: UUID
    @State private var editing = false
    @State private var draft: MeetingSummary?
    @State private var template = SummaryTemplate.default.rawValue

    var summary: MeetingSummary? { model.bundle(meetingID)?.summary }
    var busy: Bool { model.resummarizingIDs.contains(meetingID) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                controls
                if let s = editing ? draft : summary {
                    if s.isUnstructured { Label("模型輸出不是合法 JSON，以下為原始文字（未結構化）", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    if editing { editor } else { display(s) }
                } else if busy {
                    ProgressView("產生摘要中…")
                } else {
                    Text("尚未產生摘要").foregroundStyle(.secondary)
                    if case let .failed(.summarizing, msg) = model.bundle(meetingID)?.record.status { Text(msg).foregroundStyle(.red).font(.callout) }
                }
            }
            .padding()
            .frame(maxWidth: 820, alignment: .leading)
        }
        .onAppear { template = model.settings.summaryTemplateID }
    }

    var controls: some View {
        HStack {
            Picker("模板", selection: $template) {
                ForEach(SummaryTemplate.allCases, id: \.rawValue) { Text($0.displayName).tag($0.rawValue) }
            }
            .fixedSize()
            Button { Task { await model.resummarize(meetingID, templateID: template) } } label: {
                if busy { ProgressView().controlSize(.small) } else { Label("重新生成", systemImage: "sparkles") }
            }
            .disabled(busy || editing || !model.hasKey || model.bundle(meetingID)?.isReadOnly == true)
            Spacer()
            if summary != nil {
                if editing {
                    Button("取消") { editing = false; draft = nil }
                    Button("儲存") {
                        if var d = draft { d.isUserEdited = true; Task { await model.saveSummary(meetingID, d) } }
                        editing = false
                    }.buttonStyle(.borderedProminent)
                } else {
                    Button { draft = summary; editing = true } label: { Label("編輯", systemImage: "pencil") }.disabled(model.bundle(meetingID)?.isReadOnly == true)
                    Button { Task { if let md = await model.markdown(meetingID) { Platform.copy(md) } } } label: { Label(Platform.copyVerb, systemImage: "doc.on.doc") }
                }
            }
        }
        .overlay(alignment: .bottomLeading) {
            Text("摘要模型：\(model.settings.summaryModelID)").font(.caption2).foregroundStyle(.secondary).offset(y: 16)
        }
        .padding(.bottom, 10)
    }

    @ViewBuilder func display(_ s: MeetingSummary) -> some View {
        Text(s.title.isEmpty ? "（無標題）" : s.title).font(.title2.bold()).textSelection(.enabled)
        section("摘要") { Text(s.overview.isEmpty ? "（無）" : s.overview).textSelection(.enabled) }
        section("討論重點") { bullets(s.keyPoints) }
        section("決議") { bullets(s.decisions) }
        section("待辦事項") {
            if s.actionItems.isEmpty { Text("（無）").foregroundStyle(.secondary) }
            ForEach(Array(s.actionItems.enumerated()), id: \.offset) { _, a in
                HStack(alignment: .top) {
                    Image(systemName: "square")
                    VStack(alignment: .leading) {
                        Text(a.task)
                        let meta = [a.owner.map { "負責人：\($0)" }, a.due.map { "期限：\($0)" }].compactMap { $0 }
                        if !meta.isEmpty { Text(meta.joined(separator: "／")).font(.caption).foregroundStyle(.secondary) }
                    }
                }.textSelection(.enabled)
            }
        }
        section("開放問題") { bullets(s.openQuestions) }
        if s.isUserEdited { Text("已手動編輯").font(.caption).foregroundStyle(.secondary) }
    }

    @ViewBuilder var editor: some View {
        if draft != nil {
            let d = Binding(get: { draft! }, set: { draft = $0 })
            TextField("標題", text: d.title).font(.title3)
            section("摘要") { TextEditor(text: d.overview).frame(minHeight: 100) }
            section("討論重點（每行一項）") { linesEditor(d.keyPoints) }
            section("決議（每行一項）") { linesEditor(d.decisions) }
            section("待辦事項（每行：任務｜負責人｜期限）") {
                TextEditor(text: Binding(
                    get: { d.wrappedValue.actionItems.map { [$0.task, $0.owner ?? "", $0.due ?? ""].joined(separator: "｜") }.joined(separator: "\n") },
                    set: { d.wrappedValue.actionItems = $0.components(separatedBy: "\n").compactMap { line in
                        let p = line.components(separatedBy: "｜").map { $0.trimmingCharacters(in: .whitespaces) }
                        guard let task = p.first, !task.isEmpty else { return nil }
                        return ActionItem(task: task, owner: p.count > 1 && !p[1].isEmpty ? p[1] : nil, due: p.count > 2 && !p[2].isEmpty ? p[2] : nil)
                    } })).frame(minHeight: 80)
            }
            section("開放問題（每行一項）") { linesEditor(d.openQuestions) }
        }
    }

    func linesEditor(_ b: Binding<[String]>) -> some View {
        TextEditor(text: Binding(get: { b.wrappedValue.joined(separator: "\n") },
                                 set: { b.wrappedValue = $0.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }))
            .frame(minHeight: 70)
    }

    func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            content()
        }
    }

    @ViewBuilder func bullets(_ items: [String]) -> some View {
        if items.isEmpty { Text("（無）").foregroundStyle(.secondary) }
        ForEach(Array(items.enumerated()), id: \.offset) { _, i in
            HStack(alignment: .top) { Text("•"); Text(i).textSelection(.enabled) }
        }
    }
}
