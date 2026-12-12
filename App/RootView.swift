import SwiftUI
import CoreSpotlight
import UniformTypeIdentifiers
import MeetingCore

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var showRecorder = false
    @State private var showImporter = false
    @State private var showSettings = false
    @State private var columnVisibility = NavigationSplitViewVisibility.all

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $columnVisibility) {
            MeetingListView(showRecorder: $showRecorder, showImporter: $showImporter, showSettings: $showSettings)
                .navigationSplitViewColumnWidth(min: 260, ideal: 300)
        } detail: {
            if let id = model.selectedMeetingID, model.bundle(id) != nil {
                MeetingDetailView(meetingID: id).id(id)
            } else {
                EmptyStateView(showRecorder: $showRecorder, showImporter: $showImporter, showSettings: $showSettings)
            }
        }
        .sheet(isPresented: $showRecorder) { RecorderView().environment(model) }
        #if os(iOS)
        .sheet(isPresented: $showSettings) { NavigationStack { SettingsView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showSettings = false } } } }.environment(model) }
        #endif
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.mpeg4Audio, .wav, .audio], allowsMultipleSelection: false) { result in
            if case let .success(urls) = result, let url = urls.first { Task { _ = await model.createMeeting(from: url, source: .imported) } }
        }
        .sheet(item: Binding(get: { model.pendingConsentMeetingID.map(IdentifiedID.init) }, set: { model.pendingConsentMeetingID = $0?.id })) { _ in
            PrivacyConsentSheet().environment(model)
        }
        .confirmationDialog("即將上傳音訊到 Google Gemini API", isPresented: Binding(get: { model.pendingUploadConfirmationID != nil }, set: { if !$0 { model.pendingUploadConfirmationID = nil } }), titleVisibility: .visible) {
            Button("上傳並轉錄") { if let id = model.pendingUploadConfirmationID { model.pendingUploadConfirmationID = nil; model.requestProcessing(id, confirmed: true) } }
            Button("取消", role: .cancel) { model.pendingUploadConfirmationID = nil }
        } message: { Text(PrivacyNotice.firstUseConsent) }
        .alert("提示", isPresented: Binding(get: { model.alertMessage != nil }, set: { if !$0 { model.alertMessage = nil } })) {
            Button("好") { model.alertMessage = nil }
        } message: { Text(model.alertMessage ?? "") }
        .sheet(isPresented: Binding(get: { model.showPrivacyNotice }, set: { model.showPrivacyNotice = $0 })) { PrivacyNoticeSheet() }
        .onReceive(NotificationCenter.default.publisher(for: .showPrivacyNotice)) { _ in model.showPrivacyNotice = true }
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            if let s = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String, let id = UUID(uuidString: s) { model.selectedMeetingID = id }
        }
        .onOpenURL { url in
            guard url.isFileURL else { return }
            Task { _ = await model.createMeeting(from: url, source: .imported) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .showRecorder)) { _ in showRecorder = true }
        .onReceive(NotificationCenter.default.publisher(for: .showImporter)) { _ in showImporter = true }
        #if os(macOS)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            Task { _ = await model.createMeeting(from: url, source: .imported) }
            return true
        }
        #endif
    }
}

struct IdentifiedID: Identifiable { let id: UUID }

struct EmptyStateView: View {
    @Environment(AppModel.self) private var model
    @Binding var showRecorder: Bool
    @Binding var showImporter: Bool
    @Binding var showSettings: Bool

    var body: some View {
        ContentUnavailableView {
            Label(model.meetings.isEmpty ? "會議紀錄摘要" : "未選取會議", systemImage: "waveform.and.mic")
        } description: {
            if !model.hasKey {
                Text("先到設定填入 Gemini API Key，才能開始轉錄。")
            } else if model.meetings.isEmpty {
                Text("錄下會議或匯入 .m4a／.wav 音檔，取得有講者標示的繁體逐字稿與會議摘要。")
            } else {
                Text("從側邊欄選擇一場會議。")
            }
        } actions: {
            VStack(spacing: 10) {
            if !model.hasKey { settingsButton }
            HStack {
                Button { showRecorder = true } label: { Label("新錄音", systemImage: "record.circle") }.buttonStyle(.borderedProminent)
                Button { showImporter = true } label: { Label("匯入音檔", systemImage: "square.and.arrow.down") }
            }
            #if os(macOS)
            Text("也可以把音檔拖曳到視窗，或使用 ⌘N／⌘O").font(.caption).foregroundStyle(.tertiary)
            #endif
            #if DEBUG
            Button("建立示範會議（Debug／Mock）") { Task { await model.createDemoMeeting() } }.font(.caption)
            #endif
            }
        }
    }

    @ViewBuilder var settingsButton: some View {
        #if os(macOS)
        SettingsLink { Label("開啟設定…", systemImage: "gear") }
        #else
        Button { showSettings = true } label: { Label("開啟設定", systemImage: "gear") }
        #endif
    }
}

struct PrivacyNoticeSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("隱私說明").font(.title2.bold())
            PaidTierWarningView()
            Text(PrivacyNotice.dataSentList)
            Text("API Key 只存在本機 Apple Keychain，不同步到 iCloud；請求一律 store:false，轉錄完成後刪除上傳到 Google 的暫存檔。").foregroundStyle(.secondary)
            HStack { Spacer(); Button("好") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(24)
        .frame(maxWidth: 520)
    }
}

struct PrivacyConsentSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var understood = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("開始轉錄前請先了解").font(.title3.bold())
            Text(PrivacyNotice.firstUseConsent)
            PaidTierWarningView()
            Text(PrivacyNotice.dataSentList).font(.callout).foregroundStyle(.secondary)
            Toggle("我已了解", isOn: $understood)
            HStack {
                Spacer()
                Button("取消") { model.pendingConsentMeetingID = nil; dismiss() }.keyboardShortcut(.cancelAction)
                Button("繼續") { model.acknowledgePrivacy(); dismiss() }.keyboardShortcut(.defaultAction).disabled(!understood)
            }
        }
        .padding(24)
        .frame(maxWidth: 520)
    }
}
