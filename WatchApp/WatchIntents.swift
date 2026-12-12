import AppIntents

/// Siri／捷徑／Apple Watch Ultra 動作按鈕：開始與結束 iPhone 錄音
struct StartMeetingRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "開始會議錄音"
    static let description = IntentDescription("開始錄下會議內容。")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let snap = try await WatchConnector.shared.send(.start)
        return .result(dialog: IntentDialog(stringLiteral: snap.message ?? "iPhone 開始錄音"))
    }
}

struct StopMeetingRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "結束會議錄音"
    static let description = IntentDescription("結束錄音；若已設定，會自動開始轉錄。")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let snap = try await WatchConnector.shared.send(.stop)
        return .result(dialog: IntentDialog(stringLiteral: snap.message ?? "已結束錄音"))
    }
}

struct MeetingNotesShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartMeetingRecordingIntent(),
                    phrases: ["用\(.applicationName)開始錄音", "\(.applicationName)開始錄音"],
                    shortTitle: "開始錄音", systemImageName: "record.circle")
        AppShortcut(intent: StopMeetingRecordingIntent(),
                    phrases: ["用\(.applicationName)結束錄音", "\(.applicationName)結束錄音"],
                    shortTitle: "結束錄音", systemImageName: "stop.circle")
    }
}
