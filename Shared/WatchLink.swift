import Foundation

/// iPhone ⇄ Apple Watch 的訊息格式（WatchConnectivity；只傳控制指令與狀態，不含音訊、逐字稿或 API Key）
enum WatchCommand: String, Sendable {
    case start, pause, resume, stop, status
}

enum RemoteRecordingState: String, Sendable {
    case idle, recording, paused
}

struct WatchLinkSnapshot: Equatable, Sendable {
    var state: RemoteRecordingState
    /// 截至 `sentAt` 的累計錄音秒數
    var elapsed: TimeInterval
    var sentAt: Date
    /// 給使用者看的訊息（例如錯誤或「已開始轉錄」）
    var message: String?
    var ok: Bool
    var lastMeetingTitle: String?
    var lastMeetingStatus: String?

    init(state: RemoteRecordingState, elapsed: TimeInterval, sentAt: Date = Date(), message: String? = nil, ok: Bool = true,
         lastMeetingTitle: String? = nil, lastMeetingStatus: String? = nil) {
        self.state = state; self.elapsed = elapsed; self.sentAt = sentAt; self.message = message; self.ok = ok
        self.lastMeetingTitle = lastMeetingTitle; self.lastMeetingStatus = lastMeetingStatus
    }

    /// 錄音中時，用來在手錶上顯示即時計時
    var recordingStartDate: Date { sentAt.addingTimeInterval(-elapsed) }

    static let commandKey = "cmd"

    var dictionary: [String: Any] {
        var d: [String: Any] = ["state": state.rawValue, "elapsed": elapsed, "sentAt": sentAt, "ok": ok]
        if let message { d["message"] = message }
        if let lastMeetingTitle { d["lastTitle"] = lastMeetingTitle }
        if let lastMeetingStatus { d["lastStatus"] = lastMeetingStatus }
        return d
    }

    init?(dictionary d: [String: Any]) {
        guard let s = d["state"] as? String, let state = RemoteRecordingState(rawValue: s) else { return nil }
        self.init(state: state, elapsed: d["elapsed"] as? Double ?? 0, sentAt: d["sentAt"] as? Date ?? Date(),
                  message: d["message"] as? String, ok: d["ok"] as? Bool ?? true,
                  lastMeetingTitle: d["lastTitle"] as? String, lastMeetingStatus: d["lastStatus"] as? String)
    }
}
