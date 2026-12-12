import SwiftUI
import LocalAuthentication
import MeetingCore

struct PaidTierWarningView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(PaidTierWarning.line1).font(.callout.bold())
            Text(PaidTierWarning.line2).font(.callout)
            Text(PaidTierWarning.line3).font(.callout)
            Link("Gemini API 服務條款", destination: PaidTierWarning.termsURL).font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.yellow.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("paidTierWarning")
        .accessibilityValue(PaidTierWarning.text)
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var keyInput = ""
    @State private var revealedKey: String?
    @State private var confirmDeleteKey = false
    @State private var newWord = ""
    @State private var pasteText = ""
    @State private var vocabMessage: String?
    @State private var sttDraft = ""
    @State private var summaryDraft = ""
    @State private var promptDraft = ""

    var body: some View {
        #if os(macOS)
        // macOS 設定視窗：工具列分頁（HIG：Settings scene、⌘,）
        TabView {
            pane { Section { PaidTierWarningView() }; keySection; modelSection }
                .tabItem { Label("Gemini", systemImage: "key") }
            pane { chunkingSection; conversionSection; recordingSection }
                .tabItem { Label("轉錄", systemImage: "waveform") }
            pane { vocabularySection }
                .tabItem { Label("詞彙", systemImage: "character.book.closed") }
            pane { summarySection; costSection }
                .tabItem { Label("摘要", systemImage: "list.bullet.clipboard") }
            pane {
                Section { PaidTierWarningView() }
                privacySection
                #if DEBUG
                debugSection
                #endif
            }
            .tabItem { Label("隱私", systemImage: "hand.raised") }
        }
        .frame(width: 640, height: 600)
        .onAppear(perform: loadDrafts)
        #else
        Form {
            Section { PaidTierWarningView() }   // 1. 常駐、不可關閉
            keySection                          // 2
            modelSection                        // 3
            chunkingSection                     // 4
            conversionSection                   // 5
            vocabularySection                   // 6
            summarySection                      // 7
            recordingSection                    // 8
            privacySection                      // 9
            costSection                         // 10
            #if DEBUG
            debugSection
            #endif
            issuesSection
        }
        .formStyle(.grouped)
        .navigationTitle("設定")
        .onAppear(perform: loadDrafts)
        #endif
    }

    func pane<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        Form {
            content()
            issuesSection
        }
        .formStyle(.grouped)
    }

    @ViewBuilder var issuesSection: some View {
        if !model.settingsIssues.isEmpty {
            Section("提示") { ForEach(model.settingsIssues, id: \.self) { Text($0.message).foregroundStyle($0.isError ? .red : .orange) } }
        }
    }

    #if DEBUG
    var debugSection: some View {
        Section("Debug") {
            Toggle("Mock 模式（不連網，使用內建假回應）", isOn: Binding(get: { model.useMockTransport }, set: { model.useMockTransport = $0 }))
        }
    }
    #endif

    func loadDrafts() {
        sttDraft = model.settings.sttModelID; summaryDraft = model.settings.summaryModelID
        promptDraft = model.settings.customSummaryPrompt ?? ""
        model.refreshKeyStatus()
    }

    // MARK: 2. Key
    var keySection: some View {
        Section("Gemini API Key") {
            switch model.keyStatus {
            case .saved(let last4): LabeledContent("狀態", value: "已儲存（結尾 \(last4)）")
            case .notSet: LabeledContent("狀態", value: "未設定")
            case .unavailable: LabeledContent("狀態") { Text("無法讀取 Key").foregroundStyle(.red) }
            }
            HStack {
                SecureField("API Key", text: $keyInput, prompt: Text("貼上你的 API Key"))
                    .labelsHidden()
                    .accessibilityIdentifier("apiKeyField")
                    .onSubmit(saveKey)
                Button("儲存", action: saveKey).keyboardShortcut(.defaultAction).disabled(keyInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            HStack {
                Button { Task { await model.testConnection() } } label: {
                    if model.isTestingConnection { ProgressView().controlSize(.small) } else { Text("測試連線") }
                }.disabled(!model.hasKey || model.isTestingConnection)
                if let r = model.connectionResult {
                    Text(r.message).font(.callout).foregroundStyle(r == .ok || r == .okModelNotListed ? .green : .red)
                }
                Spacer()
                if case .saved = model.keyStatus {
                    Button(revealedKey == nil ? "顯示" : "隱藏") { toggleReveal() }
                    Button("刪除", role: .destructive) { confirmDeleteKey = true }
                }
            }
            if let revealedKey { Text(revealedKey).font(.caption.monospaced()).textSelection(.enabled) }
            Text("Key 只存在本機 Apple Keychain（不同步到 iCloud），App 直接連線 Google，沒有任何中介伺服器。").font(.caption).foregroundStyle(.secondary)
        }
        .confirmationDialog("刪除已儲存的 API Key？", isPresented: $confirmDeleteKey, titleVisibility: .visible) {
            Button("刪除", role: .destructive) { model.deleteKey(); revealedKey = nil }
        }
    }

    func saveKey() { model.saveKey(keyInput); keyInput = ""; revealedKey = nil }

    func toggleReveal() {
        if revealedKey != nil { revealedKey = nil; return }
        let ctx = LAContext()
        var err: NSError?
        if ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) {
            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "顯示已儲存的 Gemini API Key") { ok, _ in
                if ok { Task { @MainActor in revealedKey = model.revealKey() } }
            }
        } else {
            revealedKey = model.revealKey()
        }
    }

    // MARK: 3. 模型
    var modelSection: some View {
        Section("模型") {
            TextField("STT 模型 ID", text: $sttDraft).onSubmit { model.updateSettings { $0.sttModelID = sttDraft } }
            if model.settings.isNonDefaultSTTModel { Text("非預設模型，行為未驗證").font(.caption).foregroundStyle(.orange) }
            TextField("摘要模型 ID", text: $summaryDraft).onSubmit { model.updateSettings { $0.summaryModelID = summaryDraft } }
            if model.settings.isNonDefaultSummaryModel { Text("非預設模型，行為未驗證").font(.caption).foregroundStyle(.orange) }
            HStack {
                Button("套用") { model.updateSettings { $0.sttModelID = sttDraft; $0.summaryModelID = summaryDraft } }
                Button("還原預設") {
                    sttDraft = AppSettings.defaultSTTModelID; summaryDraft = AppSettings.defaultSummaryModelID
                    model.updateSettings { $0.sttModelID = sttDraft; $0.summaryModelID = summaryDraft }
                }
            }
            Toggle("zh-TW 語言提示（實驗；對真人語音效果未驗證）", isOn: bind(\.useZhTWHint))
        }
    }

    // MARK: 4. 切片
    var chunkingSection: some View {
        Section {
            Toggle("啟用切片", isOn: bind(\.chunking.enableChunking)).accessibilityIdentifier("enableChunking")
            if !AppComposition.isChunkingModuleAvailable { Text("切片模組已移除；超過官方說話者區分上限的音檔將可能失敗").font(.caption).foregroundStyle(.orange) }
            Group {
                Stepper(value: bind(\.chunking.chunkDurationSeconds), in: 300...(model.settings.advancedAllowLongChunks ? 3600 : 900), step: 30) {
                    LabeledContent("每段長度（秒）", value: "\(model.settings.chunking.chunkDurationSeconds)")
                }
                .accessibilityIdentifier("chunkDuration")
                Stepper(value: bind(\.chunking.chunkOverlapSeconds), in: 10...120, step: 5) {
                    LabeledContent("重疊秒數", value: "\(model.settings.chunking.chunkOverlapSeconds)")
                }
                .accessibilityIdentifier("chunkOverlap")
                if model.settings.chunking.chunkOverlapSeconds < 20 { Text("重疊太短時可能對不到講者").font(.caption).foregroundStyle(.orange) }
                Toggle("進階：官方放寬上限後（每段最長 3600 秒）", isOn: bind(\.advancedAllowLongChunks))
            }
            .disabled(!model.settings.chunking.enableChunking)
            if !model.settings.chunking.enableChunking { Text("若伺服器回錯，請重新開啟切片").font(.caption).foregroundStyle(.secondary) }
        } header: { Text("15 分鐘切片") } footer: { Text("官方目前只支援 15 分鐘內的說話者區分。建議重疊 20–60 秒。") }
    }

    // MARK: 5. 繁中
    var conversionSection: some View {
        Section("繁體中文轉換") {
            Toggle("OpenCC s2twp（簡體 → 台灣繁體與慣用詞）", isOn: bind(\.enableOpenCCS2TWP))
            if model.settings.enableOpenCCS2TWP && AppComposition.converter(settings: model.settings).identifier == ConverterIdentifier.degraded {
                Text("繁中轉換降級：只做單字轉換").font(.caption).foregroundStyle(.orange)
            }
        }
    }

    // MARK: 6. 詞彙
    var vocabularySection: some View {
        Section {
            HStack {
                TextField("新增詞彙", text: $newWord).onSubmit(addWord)
                Button("新增", action: addWord).disabled(model.settings.customVocabulary.count >= AppSettings.vocabularyLimit)
            }
            Text("\(model.settings.customVocabulary.count) / 1000").font(.caption.monospacedDigit()).accessibilityIdentifier("vocabularyCount")
            if let vocabMessage { Text(vocabMessage).font(.caption).foregroundStyle(.orange) }
            if !model.settings.customVocabulary.isEmpty {
                ScrollView {
                    FlowWords(words: model.settings.customVocabulary) { w in model.updateSettings { $0.customVocabulary.removeAll { $0 == w } } }
                }.frame(maxHeight: 140)
            }
            DisclosureGroup("貼上多行／匯入純文字") {
                TextEditor(text: $pasteText).frame(minHeight: 80)
                HStack {
                    Button("加入") {
                        var list = model.settings.customVocabulary
                        let (added, dropped) = VocabularyNormalizer.paste(pasteText, into: &list)
                        model.updateSettings { $0.customVocabulary = list }
                        vocabMessage = dropped > 0 ? "已加入 \(added) 筆；超過 1,000 筆上限，捨棄 \(dropped) 筆" : "已加入 \(added) 筆"
                        pasteText = ""
                    }
                    Button("全部清除", role: .destructive) { model.updateSettings { $0.customVocabulary = [] } }
                }
            }
        } header: { Text("自訂詞彙") } footer: { Text("專有名詞、人名、產品名可提高辨識率。重複與空白會自動整理。") }
    }

    func addWord() {
        var list = model.settings.customVocabulary
        switch VocabularyNormalizer.add(newWord, to: &list) {
        case .added: model.updateSettings { $0.customVocabulary = list }; newWord = ""; vocabMessage = nil
        case .duplicate: vocabMessage = "已存在"
        case .empty: break
        case .vocabularyFull: vocabMessage = "已達 1,000 筆上限"
        }
    }

    // MARK: 7. 摘要
    var summarySection: some View {
        Section("摘要") {
            Picker("模板", selection: bind(\.summaryTemplateID)) {
                ForEach(SummaryTemplate.allCases, id: \.rawValue) { Text($0.displayName).tag($0.rawValue) }
            }
            if model.settings.summaryTemplateID == SummaryTemplate.custom.rawValue {
                TextEditor(text: $promptDraft).frame(minHeight: 100)
                Text("可用變數：{{transcript}}、{{meeting_title}}、{{date}}。「不得編造」與「只輸出 JSON」規則一律保留。").font(.caption).foregroundStyle(.secondary)
                Button("儲存提示詞") { model.updateSettings { $0.customSummaryPrompt = promptDraft.isEmpty ? nil : promptDraft } }
            }
        }
    }

    // MARK: 8. 錄音
    var recordingSection: some View {
        Section("錄音品質") {
            Picker("品質", selection: bind(\.recordingPresetKind)) {
                ForEach(RecordingPresetKind.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
        }
    }

    // MARK: 9. 隱私
    var privacySection: some View {
        Section("隱私") {
            Toggle("每次上傳前確認", isOn: bind(\.confirmBeforeEachUpload))
            Toggle("處理後保留切片檔", isOn: bind(\.keepChunkFilesAfterProcessing))
            #if os(iOS)
            Toggle("Apple Watch 結束錄音後自動開始轉錄", isOn: bind(\.autoTranscribeAfterWatchStop))
            #endif
            DisclosureGroup("隱私說明") { Text(PrivacyNotice.dataSentList).font(.callout) }
        }
    }

    // MARK: 10. 費用
    var costSection: some View {
        Section {
            LabeledContent("每分鐘估算單價（USD）") {
                TextField("", value: bind(\.estimatedUSDPerAudioMinute), format: .number.precision(.fractionLength(4))).multilineTextAlignment(.trailing).frame(width: 100)
            }
        } header: { Text("費用估算") } footer: { Text("推算值：依實測回傳 token 數乘牌價，非實際帳單。") }
    }

    func bind<T>(_ kp: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(get: { model.settings[keyPath: kp] }, set: { v in model.updateSettings { $0[keyPath: kp] = v } })
    }
}

struct FlowWords: View {
    let words: [String]
    let onDelete: (String) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(words, id: \.self) { w in
                HStack(spacing: 4) {
                    Text(w).lineLimit(1)
                    Button { onDelete(w) } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless)
                }
                .font(.caption)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(.quaternary.opacity(0.4), in: Capsule())
            }
        }
    }
}
