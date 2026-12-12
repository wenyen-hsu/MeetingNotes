import SwiftUI
import MeetingCore
#if os(macOS)
import AppKit
#endif

@main
struct MeetingNotesApp: App {
    @State private var model = AppModel()
    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                #if os(macOS)
                .frame(minWidth: 820, minHeight: 540)
                #endif
        }
        .handlesExternalEvents(matching: ["*"])
        #if os(macOS)
        .defaultSize(width: 1120, height: 740)
        .windowToolbarStyle(.unified)
        .commands { AppCommands(model: model) }
        #endif
        #if os(macOS)
        Settings {
            SettingsView()
                .environment(model)
        }
        #endif
    }
}

extension Notification.Name {
    static let showRecorder = Notification.Name("MeetingNotes.showRecorder")
    static let showImporter = Notification.Name("MeetingNotes.showImporter")
    static let exportMarkdown = Notification.Name("MeetingNotes.exportMarkdown")
    static let deleteSelectedMeeting = Notification.Name("MeetingNotes.deleteSelectedMeeting")
    static let confirmRetranscribe = Notification.Name("MeetingNotes.confirmRetranscribe")
    static let playerCommand = Notification.Name("MeetingNotes.playerCommand")
    static let showPrivacyNotice = Notification.Name("MeetingNotes.showPrivacyNotice")
}

enum PlayerCommand: String { case toggle, back, forward, faster, slower }

#if os(macOS)
/// 選單列（HIG Rule 1.1–1.6）：每個動作都有固定位置與快速鍵
struct AppCommands: Commands {
    let model: AppModel
    @Environment(\.openURL) private var openURL

    var selected: MeetingBundle? { model.bundle(model.selectedMeetingID) }
    var hasTranscript: Bool { selected?.transcript != nil }
    var isBusy: Bool { model.selectedMeetingID.map(model.isProcessing) ?? false }

    func post(_ name: Notification.Name, _ object: Any? = nil) { NotificationCenter.default.post(name: name, object: object) }

    var body: some Commands {
        SidebarCommands()
        ToolbarCommands()

        CommandGroup(replacing: .newItem) {
            Button("新錄音…") { post(.showRecorder) }.keyboardShortcut("n")
            Button("匯入音檔…") { post(.showImporter) }.keyboardShortcut("o")
        }
        CommandGroup(replacing: .importExport) {
            Button("匯出 Markdown…") { post(.exportMarkdown) }.keyboardShortcut("e").disabled(selected == nil)
            Button("拷貝 Markdown") {
                if let id = model.selectedMeetingID { Task { if let md = await model.markdown(id) { Platform.copy(md) } } }
            }
            .keyboardShortcut("c", modifiers: [.command, .shift]).disabled(selected == nil)
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            Button("尋找逐字稿…") { model.showFindBar() }.keyboardShortcut("f").disabled(!hasTranscript)
            Button("找下一個") { model.findStep(+1) }.keyboardShortcut("g").disabled(!model.findBarVisible)
            Button("找上一個") { model.findStep(-1) }.keyboardShortcut("g", modifiers: [.command, .shift]).disabled(!model.findBarVisible)
        }

        CommandGroup(after: .toolbar) {
            Picker("檢視", selection: Binding(get: { model.detailTab }, set: { model.detailTab = $0 })) {
                Text("逐字稿").tag(DetailTab.transcript).keyboardShortcut("1")
                Text("會議摘要").tag(DetailTab.summary).keyboardShortcut("2")
            }
            .pickerStyle(.inline)
            .disabled(!hasTranscript)
            Toggle("顯示原文（模型輸出）", isOn: Binding(get: { model.showRawText }, set: { model.showRawText = $0 }))
                .keyboardShortcut("r", modifiers: [.command, .control])
            Toggle("播放時自動捲動", isOn: Binding(get: { model.autoScroll }, set: { model.autoScroll = $0 }))
            Divider()
        }

        CommandMenu("會議") {
            Button("開始轉錄") { if let id = model.selectedMeetingID { model.requestProcessing(id) } }
                .keyboardShortcut("r").disabled(selected == nil || hasTranscript || isBusy || !model.hasKey)
            Button("取消處理") { if let id = model.selectedMeetingID { model.cancelProcessing(id) } }
                .keyboardShortcut(".").disabled(!isBusy)
            Divider()
            Button("重新轉錄…") { post(.confirmRetranscribe) }
                .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(selected == nil || isBusy || !model.hasKey)
            Button("重新組裝（不呼叫 API）") { if let id = model.selectedMeetingID { Task { await model.reassemble(id) } } }
                .keyboardShortcut("r", modifiers: [.command, .option]).disabled(!hasTranscript || isBusy)
            Button("重新產生摘要") { if let id = model.selectedMeetingID { Task { await model.resummarize(id) } } }
                .keyboardShortcut("s", modifiers: [.command, .option]).disabled(!hasTranscript || isBusy || !model.hasKey)
            Divider()
            Button("移到垃圾桶") { post(.deleteSelectedMeeting) }
                .keyboardShortcut(.delete, modifiers: .command).disabled(selected == nil)
        }

        CommandMenu("播放") {
            Button("播放／暫停") { post(.playerCommand, PlayerCommand.toggle) }.keyboardShortcut("p", modifiers: [.command, .option]).disabled(selected == nil)
            Button("倒退 15 秒") { post(.playerCommand, PlayerCommand.back) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option]).disabled(selected == nil)
            Button("快轉 15 秒") { post(.playerCommand, PlayerCommand.forward) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option]).disabled(selected == nil)
            Divider()
            Button("加快速度") { post(.playerCommand, PlayerCommand.faster) }.keyboardShortcut("]", modifiers: [.command, .option]).disabled(selected == nil)
            Button("減慢速度") { post(.playerCommand, PlayerCommand.slower) }.keyboardShortcut("[", modifiers: [.command, .option]).disabled(selected == nil)
        }

        CommandGroup(replacing: .help) {
            Button("隱私說明…") { post(.showPrivacyNotice) }
            Button("Gemini API 服務條款") { openURL(PaidTierWarning.termsURL) }
            Button("取得 Gemini API Key") { openURL(URL(string: "https://aistudio.google.com/apikey")!) }
            Divider()
            Button("會議紀錄專案頁（GitHub）") { openURL(URL(string: "https://github.com/wenyen-hsu/MeetingNotes")!) }
        }
    }
}

/// Dock 選單（HIG Rule 8.1）
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        for (title, sel) in [("新錄音", #selector(newRecording)), ("匯入音檔…", #selector(importAudio))] {
            let item = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        return menu
    }
    @objc func newRecording() { NSApp.activate(); NotificationCenter.default.post(name: .showRecorder, object: nil) }
    @objc func importAudio() { NSApp.activate(); NotificationCenter.default.post(name: .showImporter, object: nil) }
}
#endif
